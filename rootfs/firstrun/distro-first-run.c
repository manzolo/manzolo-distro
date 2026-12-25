/* distro-first-run: the questions of the first start.
 *
 * A system that nobody installed (a disk file for Ventoy) comes with the
 * choices of who built it, and with no password. Before the first desktop
 * this window asks for the keyboard, the time zone, the name of the PC, a
 * password, and whether the PC asks for it when it starts. It is alone on
 * the screen, inside cage (distro-first-run-session), and looks like the
 * login window: the same style sheet.
 *
 * The keyboard comes first, and what is typed after it is typed with it:
 * cage has one layout for its whole life, so choosing another one writes the
 * answers given so far (never the password) in a file and ends the window
 * with "again" next to it; distro-first-run-session starts both again.
 *
 * Nothing is changed here: the answers go, one per line, to the standard
 * input of distro-first-run-apply, run as root through sudo. The password is
 * the last line and is never an argument of a command.
 *
 * Environment: DISTRO_FIRST_RUN_APPLY (the command, default "sudo -n
 * /usr/local/sbin/distro-first-run-apply"), DISTRO_FIRST_RUN_STATE (the
 * file of the answers so far, default $XDG_RUNTIME_DIR/distro-first-run),
 * DISTRO_FIRST_RUN_MARK (the file that says the questions are still to be
 * asked, default /etc/distro/first-run), DISTRO_XKB_LIST (the layouts,
 * default /usr/share/X11/xkb/rules/base.lst), DISTRO_ZONEINFO (default
 * /usr/share/zoneinfo), and those of the login window for the style sheet,
 * the picture behind and the logo.
 */
#include <gtk/gtk.h>
#include <gio/gio.h>
#include <pwd.h>
#include <string.h>
#include <unistd.h>

typedef struct {
    GtkWidget *window, *keyboard, *try, *zone, *host, *password, *again, *ask, *start, *message, *spinner;
    GPtrArray *layouts;    /* the ids, in the order of the list */
    GPtrArray *zones;
    gboolean busy;
    gboolean filling;      /* the list is being filled: not a choice */
    int result;            /* what main returns */
} App;

static App app;

static gboolean italian(void)
{
    const char *l = g_getenv("LANG");
    return l && g_str_has_prefix(l, "it");
}
#define T(en, it) (italian() ? (it) : (en))

static const char *setting(const char *var, const char *fallback)
{
    const char *v = g_getenv(var);
    return v && *v ? v : fallback;
}

static char *state_file(void)
{
    const char *given = g_getenv("DISTRO_FIRST_RUN_STATE");
    if (given && *given) return g_strdup(given);
    return g_build_filename(g_get_user_runtime_dir(), "distro-first-run", NULL);
}

/* ---- what can be chosen -------------------------------------------------- */

typedef struct { char *id, *label; } Layout;

static int by_label(gconstpointer a, gconstpointer b)
{
    const Layout *x = *(Layout *const *)a, *y = *(Layout *const *)b;
    return g_utf8_collate(x->label, y->label);
}

/* The "! layout" part of xkb's list: "  it              Italian". */
static GPtrArray *read_layouts(void)
{
    GPtrArray *found = g_ptr_array_new();
    char *text = NULL;
    if (g_file_get_contents(setting("DISTRO_XKB_LIST", "/usr/share/X11/xkb/rules/base.lst"), &text, NULL, NULL)) {
        char **lines = g_strsplit(text, "\n", -1);
        gboolean inside = FALSE;
        for (char **l = lines; *l; l++) {
            if ((*l)[0] == '!') { inside = g_str_has_prefix(*l, "! layout"); continue; }
            if (!inside) continue;
            char *line = g_strstrip(*l);
            char *gap = line;
            while (*gap && !g_ascii_isspace(*gap)) gap++;
            if (!*line || !*gap) continue;
            *gap++ = 0;
            Layout *one = g_new0(Layout, 1);
            one->id = g_strdup(line);
            one->label = g_strdup_printf("%s (%s)", g_strstrip(gap), line);
            g_ptr_array_add(found, one);
        }
        g_strfreev(lines);
        g_free(text);
    }
    g_ptr_array_sort(found, by_label);
    return found;
}

static gboolean is_zone(const char *name)
{
    if (!name || !*name || name[0] == '/' || strstr(name, "..")) return FALSE;
    for (const char *c = name; *c; c++)
        if (!g_ascii_isalnum(*c) && !strchr("/_+-", *c)) return FALSE;
    char *path = g_build_filename(setting("DISTRO_ZONEINFO", "/usr/share/zoneinfo"), name, NULL);
    gboolean ok = g_file_test(path, G_FILE_TEST_IS_REGULAR);
    g_free(path);
    return ok;
}

/* The names of the time zones: the third column of zone1970.tab (or of
 * zone.tab), and UTC. */
static GPtrArray *read_zones(void)
{
    GPtrArray *found = g_ptr_array_new_with_free_func(g_free);
    static const char *const tables[] = { "zone1970.tab", "zone.tab", NULL };
    for (int t = 0; tables[t] && !found->len; t++) {
        char *path = g_build_filename(setting("DISTRO_ZONEINFO", "/usr/share/zoneinfo"), tables[t], NULL);
        char *text = NULL;
        if (g_file_get_contents(path, &text, NULL, NULL)) {
            char **lines = g_strsplit(text, "\n", -1);
            for (char **l = lines; *l; l++) {
                if ((*l)[0] == '#' || !(*l)[0]) continue;
                char **cols = g_strsplit(*l, "\t", 4);
                if (g_strv_length(cols) >= 3) g_ptr_array_add(found, g_strdup(cols[2]));
                g_strfreev(cols);
            }
            g_strfreev(lines);
            g_free(text);
        }
        g_free(path);
    }
    g_ptr_array_add(found, g_strdup("UTC"));
    return found;
}

/* g_ptr_array_sort hands pointers to the elements. */
static int by_name(gconstpointer a, gconstpointer b)
{
    return g_ascii_strcasecmp(*(char *const *)a, *(char *const *)b);
}

/* The time zone of this system: where /etc/localtime points. */
static char *system_zone(void)
{
    char *target = g_file_read_link(setting("DISTRO_LOCALTIME", "/etc/localtime"), NULL);
    char *zone = NULL;
    if (target) {
        const char *at = strstr(target, "zoneinfo/");
        if (at) zone = g_strdup(at + strlen("zoneinfo/"));
        g_free(target);
    }
    return zone ? zone : g_strdup("UTC");
}

static gboolean is_host(const char *name)
{
    return g_regex_match_simple("^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$", name, 0, 0);
}

/* ---- the answers --------------------------------------------------------- */

static const char *chosen_layout(void)
{
    int i = gtk_combo_box_get_active(GTK_COMBO_BOX(app.keyboard));
    return i >= 0 && (guint)i < app.layouts->len ? g_ptr_array_index(app.layouts, i) : "";
}

static gboolean asks(void)
{
    return gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(app.ask));
}

/* What was answered so far, without the password: for the window that comes
 * after this one when the keyboard changes. */
static gboolean save_state(void)
{
    char *text = g_strdup_printf("keyboard=%s\ntimezone=%s\nhostname=%s\nask=%s\n", chosen_layout(),
                                 gtk_entry_get_text(GTK_ENTRY(app.zone)), gtk_entry_get_text(GTK_ENTRY(app.host)),
                                 asks() ? "yes" : "no");
    char *file = state_file();
    char *flag = g_strconcat(file, ".again", NULL);
    gboolean ok = g_file_set_contents(file, text, -1, NULL) && g_file_set_contents(flag, "", 0, NULL);
    g_free(flag);
    g_free(file);
    g_free(text);
    return ok;
}

static char *state_value(const char *text, const char *key)
{
    char *prefix = g_strconcat(key, "=", NULL);
    char **lines = g_strsplit(text, "\n", -1);
    char *value = NULL;
    for (char **l = lines; *l && !value; l++)
        if (g_str_has_prefix(*l, prefix)) value = g_strdup(*l + strlen(prefix));
    g_strfreev(lines);
    g_free(prefix);
    return value;
}

static void show_message(const char *text)
{
    gtk_label_set_text(GTK_LABEL(app.message), text ? text : "");
    gtk_widget_set_visible(app.message, text && *text);
}

static void set_busy(gboolean busy)
{
    app.busy = busy;
    GtkWidget *all[] = { app.keyboard, app.try, app.zone, app.host, app.password, app.again, app.ask, app.start };
    for (guint i = 0; i < G_N_ELEMENTS(all); i++) gtk_widget_set_sensitive(all[i], !busy);
    if (busy) gtk_spinner_start(GTK_SPINNER(app.spinner));
    else gtk_spinner_stop(GTK_SPINNER(app.spinner));
    gtk_widget_set_visible(app.spinner, busy);
}

/* Not from inside a signal of one of its own widgets: when that is over. */
static gboolean leave_now(gpointer data)
{
    (void)data;
    if (app.window) gtk_widget_destroy(app.window);
    return G_SOURCE_REMOVE;
}

static void leave(int result)
{
    app.result = result;
    app.busy = TRUE;
    g_idle_add(leave_now, NULL);
}

/* Another keyboard: the window ends, and comes back with that one. */
static void on_keyboard(void)
{
    if (app.filling || app.busy) return;
    if (!save_state()) {
        show_message(T("The keyboard could not be changed here: it can be, later, from the settings.",
                       "Qui non è stato possibile cambiare tastiera: si può fare dopo, dalle impostazioni."));
        return;
    }
    leave(10);
}

static void wipe(GtkWidget *entry)
{
    gtk_entry_set_text(GTK_ENTRY(entry), "");
}

static void applied(GObject *src, GAsyncResult *res, gpointer data)
{
    (void)data;
    GError *err = NULL;
    char *out = NULL, *errout = NULL;
    gboolean ok = g_subprocess_communicate_utf8_finish(G_SUBPROCESS(src), res, &out, &errout, &err)
               && g_subprocess_get_successful(G_SUBPROCESS(src));
    set_busy(FALSE);
    if (ok) {
        leave(0);
    } else {
        char *why = g_strstrip(g_strdup(err ? err->message : errout && *errout ? errout : ""));
        char *text = g_strdup_printf("%s%s%s", T("Nothing was changed.", "Non è stato cambiato niente."),
                                     *why ? "\n" : "", why);
        show_message(text);
        g_free(text);
        g_free(why);
        gtk_widget_grab_focus(app.password);
    }
    g_clear_error(&err);
    g_free(out);
    g_free(errout);
}

static void on_start(void)
{
    if (app.busy) return;
    const char *zone = gtk_entry_get_text(GTK_ENTRY(app.zone));
    const char *host = gtk_entry_get_text(GTK_ENTRY(app.host));
    const char *password = gtk_entry_get_text(GTK_ENTRY(app.password));
    const char *wrong = NULL;
    GtkWidget *where = NULL;
    if (!is_zone(zone)) {
        wrong = T("No such time zone: write the first letters and choose one, as Europe/Rome.",
                  "Questo fuso orario non esiste: scrivi le prime lettere e scegline uno, come Europe/Rome.");
        where = app.zone;
    } else if (!is_host(host)) {
        wrong = T("The name of the PC: letters, digits and hyphens, not at the ends.",
                  "Il nome del PC: lettere, cifre e trattini, non all'inizio né alla fine.");
        where = app.host;
    } else if (!*password) {
        wrong = T("The password cannot be empty.", "La password non può essere vuota.");
        where = app.password;
    } else if (strchr(password, '\n') || strchr(password, '\r')) {
        wrong = T("The password cannot hold a line break.", "La password non può contenere un a capo.");
        where = app.password;
    } else if (strcmp(password, gtk_entry_get_text(GTK_ENTRY(app.again)))) {
        wrong = T("The two passwords differ.", "Le due password sono diverse.");
        where = app.again;
    }
    if (wrong) {
        show_message(wrong);
        gtk_widget_grab_focus(where);
        return;
    }
    char *answers = g_strdup_printf("keyboard=%s\ntimezone=%s\nhostname=%s\nautologin=%s\npassword=%s\n",
                                    chosen_layout(), zone, host, asks() ? "no" : "yes", password);
    wipe(app.password);
    wipe(app.again);
    show_message(NULL);

    GError *err = NULL;
    char **argv = NULL;
    GSubprocess *apply = NULL;
    if (g_shell_parse_argv(setting("DISTRO_FIRST_RUN_APPLY", "sudo -n /usr/local/sbin/distro-first-run-apply"),
                           NULL, &argv, &err))
        apply = g_subprocess_newv((const char *const *)argv,
                                  G_SUBPROCESS_FLAGS_STDIN_PIPE | G_SUBPROCESS_FLAGS_STDOUT_PIPE
                                      | G_SUBPROCESS_FLAGS_STDERR_PIPE, &err);
    g_strfreev(argv);
    if (!apply) {
        show_message(err->message);
        g_error_free(err);
    } else {
        set_busy(TRUE);
        g_subprocess_communicate_utf8_async(apply, answers, NULL, applied, NULL);
        g_object_unref(apply);
    }
    memset(answers, 0, strlen(answers));
    g_free(answers);
}

/* Somebody answered from elsewhere (a console): nothing left to ask. */
static gboolean look_at_mark(gpointer data)
{
    (void)data;
    if (app.busy || !app.window) return G_SOURCE_CONTINUE;
    if (!g_file_test(setting("DISTRO_FIRST_RUN_MARK", "/etc/distro/first-run"), G_FILE_TEST_EXISTS)) {
        leave(0);
        return G_SOURCE_REMOVE;
    }
    return G_SOURCE_CONTINUE;
}

/* ---- the window ---------------------------------------------------------- */

static void on_destroy(void)
{
    app.window = NULL;
    if (gtk_main_level()) gtk_main_quit();
}

static void add_style(GtkCssProvider *p)
{
    gtk_style_context_add_provider_for_screen(gdk_screen_get_default(), GTK_STYLE_PROVIDER(p),
                                              GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_unref(p);
}

/* As the login window: its style sheet, or enough to read this one. */
static void load_style(void)
{
    GError *err = NULL;
    GtkCssProvider *p = gtk_css_provider_new();
    if (!gtk_css_provider_load_from_path(p, setting("DISTRO_GREETER_STYLE", "/usr/share/distro/greeter.css"), &err)) {
        g_printerr("distro-first-run: %s\n", err->message);
        g_error_free(err);
        g_object_unref(p);
        p = gtk_css_provider_new();
        gtk_css_provider_load_from_data(p, ".card { background-color: @theme_bg_color; padding: 28px 32px; }", -1, NULL);
    }
    add_style(p);
    p = gtk_css_provider_new();
    gtk_css_provider_load_from_data(p, ".card .hint { opacity: 0.7; font-size: 90%; }", -1, NULL);
    add_style(p);

    const char *bg = setting("DISTRO_GREETER_BACKGROUND", "/usr/share/backgrounds/distro/wallpaper.jpg");
    if (g_file_test(bg, G_FILE_TEST_EXISTS)) {
        char *css = g_strdup_printf("window.greeter { background-image: url(\"file://%s\");"
                                    " background-size: cover; background-position: center; }", bg);
        p = gtk_css_provider_new();
        gtk_css_provider_load_from_data(p, css, -1, NULL);
        add_style(p);
        g_free(css);
    }
}

static GtkWidget *label(const char *text, const char *class)
{
    GtkWidget *l = gtk_label_new(text);
    gtk_label_set_xalign(GTK_LABEL(l), 0);
    gtk_label_set_line_wrap(GTK_LABEL(l), TRUE);
    gtk_label_set_max_width_chars(GTK_LABEL(l), 48);
    if (class) gtk_style_context_add_class(gtk_widget_get_style_context(l), class);
    return l;
}

static GtkWidget *entry(const char *name, const char *placeholder, gboolean secret)
{
    GtkWidget *e = gtk_entry_new();
    gtk_widget_set_name(e, name);
    gtk_widget_set_hexpand(e, TRUE);
    if (placeholder) gtk_entry_set_placeholder_text(GTK_ENTRY(e), placeholder);
    if (secret) {
        gtk_entry_set_visibility(GTK_ENTRY(e), FALSE);
        gtk_entry_set_input_purpose(GTK_ENTRY(e), GTK_INPUT_PURPOSE_PASSWORD);
    }
    return e;
}

static void row(GtkWidget *grid, int at, const char *text, GtkWidget *field)
{
    GtkWidget *l = label(text, NULL);
    gtk_grid_attach(GTK_GRID(grid), l, 0, at, 1, 1);
    gtk_grid_attach(GTK_GRID(grid), field, 1, at, 1, 1);
}

static void build_window(const char *keyboard)
{
    load_style();
    char *text = NULL, *file = state_file();
    if (!g_file_get_contents(file, &text, NULL, NULL)) text = g_strdup("");
    g_free(file);

    app.window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
    gtk_widget_set_name(app.window, "first-run");
    gtk_style_context_add_class(gtk_widget_get_style_context(app.window), "greeter");
    gtk_window_set_title(GTK_WINDOW(app.window), T("Welcome", "Benvenuto"));
    gtk_window_set_default_size(GTK_WINDOW(app.window), 1024, 700);
    g_signal_connect(app.window, "destroy", G_CALLBACK(on_destroy), NULL);

    GtkWidget *overlay = gtk_overlay_new();
    gtk_container_add(GTK_CONTAINER(app.window), overlay);
    GtkWidget *fill = gtk_event_box_new();
    gtk_widget_set_hexpand(fill, TRUE);
    gtk_widget_set_vexpand(fill, TRUE);
    gtk_container_add(GTK_CONTAINER(overlay), fill);

    GtkWidget *card = gtk_box_new(GTK_ORIENTATION_VERTICAL, 12);
    gtk_widget_set_name(card, "card");
    gtk_style_context_add_class(gtk_widget_get_style_context(card), "card");
    gtk_widget_set_halign(card, GTK_ALIGN_CENTER);
    gtk_widget_set_valign(card, GTK_ALIGN_CENTER);
    gtk_widget_set_size_request(card, 520, -1);
    gtk_overlay_add_overlay(GTK_OVERLAY(overlay), card);

    const char *lp = setting("DISTRO_GREETER_LOGO", "/usr/share/icons/hicolor/128x128/apps/distro-logo.png");
    GdkPixbuf *pb = gdk_pixbuf_new_from_file_at_size(lp, 72, 72, NULL);
    if (pb) {
        gtk_box_pack_start(GTK_BOX(card), gtk_image_new_from_pixbuf(pb), FALSE, FALSE, 0);
        g_object_unref(pb);
    }
    char *name = g_get_os_info(G_OS_INFO_KEY_NAME);
    char *version = g_get_os_info(G_OS_INFO_KEY_VERSION_ID);
    char *both = name && version ? g_strdup_printf("%s %s", name, version) : NULL;
    GtkWidget *title = gtk_label_new(both ? both : name ? name : T("Welcome", "Benvenuto"));
    g_free(both);
    g_free(version);
    g_free(name);
    gtk_style_context_add_class(gtk_widget_get_style_context(title), "system");
    gtk_box_pack_start(GTK_BOX(card), title, FALSE, FALSE, 0);
    GtkWidget *intro = label(T("A few choices before the first desktop. They are asked once.",
                               "Poche scelte prima della scrivania. Si fanno una volta sola."), "hint");
    gtk_label_set_xalign(GTK_LABEL(intro), 0.5);
    gtk_box_pack_start(GTK_BOX(card), intro, FALSE, FALSE, 0);

    GtkWidget *grid = gtk_grid_new();
    gtk_grid_set_row_spacing(GTK_GRID(grid), 8);
    gtk_grid_set_column_spacing(GTK_GRID(grid), 12);
    gtk_box_pack_start(GTK_BOX(card), grid, FALSE, FALSE, 0);

    /* The keyboard: the one this window was started with is the chosen one. */
    GPtrArray *layouts = read_layouts();
    app.layouts = g_ptr_array_new_with_free_func(g_free);
    app.keyboard = gtk_combo_box_text_new();
    gtk_widget_set_name(app.keyboard, "keyboard");
    gtk_widget_set_hexpand(app.keyboard, TRUE);
    app.filling = TRUE;
    int active = -1;
    for (guint i = 0; i < layouts->len; i++) {
        Layout *one = g_ptr_array_index(layouts, i);
        gtk_combo_box_text_append_text(GTK_COMBO_BOX_TEXT(app.keyboard), one->label);
        g_ptr_array_add(app.layouts, one->id);
        if (!strcmp(one->id, keyboard)) active = (int)i;
        g_free(one->label);
        g_free(one);
    }
    g_ptr_array_free(layouts, TRUE);
    if (active < 0) {   /* a layout the list does not know: it stays, by its name */
        gtk_combo_box_text_append_text(GTK_COMBO_BOX_TEXT(app.keyboard), keyboard);
        g_ptr_array_add(app.layouts, g_strdup(keyboard));
        active = (int)app.layouts->len - 1;
    }
    gtk_combo_box_set_wrap_width(GTK_COMBO_BOX(app.keyboard), 3);
    gtk_combo_box_set_active(GTK_COMBO_BOX(app.keyboard), active);
    app.filling = FALSE;
    g_signal_connect(app.keyboard, "changed", G_CALLBACK(on_keyboard), NULL);
    row(grid, 0, T("Keyboard", "Tastiera"), app.keyboard);
    app.try = entry("try", T("Try the keys here:  @ # [ ] { } ' \"", "Prova qui i tasti:  è à ò @ # [ ] { }"), FALSE);
    gtk_grid_attach(GTK_GRID(grid), app.try, 1, 1, 1, 1);

    app.zones = read_zones();
    g_ptr_array_sort(app.zones, by_name);
    app.zone = entry("zone", "Europe/Rome", FALSE);
    GtkListStore *store = gtk_list_store_new(1, G_TYPE_STRING);
    for (guint i = 0; i < app.zones->len; i++) {
        GtkTreeIter it;
        gtk_list_store_append(store, &it);
        gtk_list_store_set(store, &it, 0, g_ptr_array_index(app.zones, i), -1);
    }
    GtkEntryCompletion *complete = gtk_entry_completion_new();
    gtk_entry_completion_set_model(complete, GTK_TREE_MODEL(store));
    gtk_entry_completion_set_text_column(complete, 0);
    gtk_entry_completion_set_minimum_key_length(complete, 1);
    gtk_entry_completion_set_inline_completion(complete, TRUE);
    gtk_entry_set_completion(GTK_ENTRY(app.zone), complete);
    g_object_unref(complete);
    g_object_unref(store);
    char *zone = state_value(text, "timezone");
    if (!zone) zone = system_zone();
    gtk_entry_set_text(GTK_ENTRY(app.zone), zone);
    g_free(zone);
    row(grid, 2, T("Time zone", "Fuso orario"), app.zone);

    app.host = entry("host", NULL, FALSE);
    char *host = state_value(text, "hostname");
    gtk_entry_set_text(GTK_ENTRY(app.host), host ? host : g_get_host_name());
    g_free(host);
    gtk_entry_set_max_length(GTK_ENTRY(app.host), 63);
    row(grid, 3, T("Name of this PC", "Nome di questo PC"), app.host);

    struct passwd *me = getpwuid(getuid());
    char *who = g_strdup_printf(T("Password of %s", "Password di %s"), me ? me->pw_name : "?");
    app.password = entry("password", NULL, TRUE);
    row(grid, 4, who, app.password);
    g_free(who);
    app.again = entry("again", NULL, TRUE);
    row(grid, 5, T("Once more", "Ancora una volta"), app.again);
    g_signal_connect_swapped(app.again, "activate", G_CALLBACK(on_start), NULL);

    app.ask = gtk_check_button_new_with_mnemonic(T("_Ask for the password when the PC starts",
                                                   "_Chiedi la password all'accensione"));
    gtk_widget_set_name(app.ask, "ask");
    char *ask = state_value(text, "ask");
    gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(app.ask), !ask || strcmp(ask, "no"));
    g_free(ask);
    gtk_grid_attach(GTK_GRID(grid), app.ask, 1, 6, 1, 1);
    GtkWidget *hint = label(T("The password is asked for what an administrator does, and to unlock the screen.",
                              "La password serve per i comandi da amministratore e per sbloccare lo schermo."), "hint");
    gtk_grid_attach(GTK_GRID(grid), hint, 1, 7, 1, 1);

    app.message = gtk_label_new("");
    gtk_widget_set_name(app.message, "message");
    gtk_style_context_add_class(gtk_widget_get_style_context(app.message), "message");
    gtk_label_set_line_wrap(GTK_LABEL(app.message), TRUE);
    gtk_label_set_max_width_chars(GTK_LABEL(app.message), 56);
    gtk_box_pack_start(GTK_BOX(card), app.message, FALSE, FALSE, 0);

    GtkWidget *last = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    app.spinner = gtk_spinner_new();
    gtk_box_pack_start(GTK_BOX(last), app.spinner, FALSE, FALSE, 0);
    app.start = gtk_button_new_with_mnemonic(T("_Start", "_Comincia"));
    gtk_widget_set_name(app.start, "start");
    gtk_style_context_add_class(gtk_widget_get_style_context(app.start), "suggested-action");
    g_signal_connect_swapped(app.start, "clicked", G_CALLBACK(on_start), NULL);
    gtk_box_pack_end(GTK_BOX(last), app.start, FALSE, FALSE, 0);
    gtk_box_pack_start(GTK_BOX(card), last, FALSE, FALSE, 0);

    g_free(text);
    gtk_widget_show_all(app.window);
    gtk_widget_hide(app.spinner);
    gtk_widget_hide(app.message);
    gtk_widget_grab_focus(app.keyboard);
    g_timeout_add_seconds(1, look_at_mark, NULL);
}

#ifndef DISTRO_FIRST_RUN_NO_MAIN
int main(int argc, char **argv)
{
    gtk_init(&argc, &argv);
    const char *keyboard = "us";
    for (int i = 1; i + 1 < argc; i++)
        if (!strcmp(argv[i], "--keyboard")) keyboard = argv[i + 1];
    g_object_set(gtk_settings_get_default(), "gtk-application-prefer-dark-theme", TRUE, NULL);
    app.result = 1;    /* closed without an answer */
    build_window(keyboard);
    gtk_window_fullscreen(GTK_WINDOW(app.window));
    gtk_main();
    return app.result;
}
#endif
