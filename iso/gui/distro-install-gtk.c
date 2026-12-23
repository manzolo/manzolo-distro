/* distro-install-gtk: the graphical face of distro-install.
 *
 * It asks the same things (disk, name of the PC, password, automatic login),
 * shows the same warning, then runs distro-install with --yes and follows its
 * output: the steps it prints ("==> ...") and the percentage rsync gives
 * while copying. All the checks stay in distro-install; this window only
 * asks and shows. The disk goes with the id --list gave, so that a disk
 * swapped meanwhile for another one with the same name is refused.
 *
 * DISTRO_INSTALL names the command to run (default: sudo -n distro-install),
 * so that the tests can put a fake one in its place.
 */
#include <gtk/gtk.h>
#include <glib/gstdio.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define DEFAULT_COMMAND "sudo -n /usr/local/sbin/distro-install"

typedef struct {
    GtkWidget *window, *stack;
    /* the form */
    GtkWidget *disks_box, *no_disks, *hostname, *password, *again, *autologin, *hint, *install;
    GSList *disk_group;
    char *user;
    /* the work */
    GtkWidget *step, *progress, *work_note, *log_view;
    GtkTextBuffer *log;
    GString *pending;
    guint pulse;
    gboolean copying, running, erased;
    int waiting;              /* the output's end and the exit, both needed */
    char *password_file, *last_line;
    /* the question before erasing */
    GtkWidget *confirm_title, *confirm_text, *erase;
    /* the end */
    GtkWidget *result_title, *result_text, *poweroff, *details;
    int exit_status;
} App;

static App app;

/* Italian if the system speaks it, English otherwise. */
static gboolean italian(void)
{
    const char *l = g_getenv("LANG");
    return l && g_str_has_prefix(l, "it");
}
#define T(en, it) (italian() ? (it) : (en))

static char **command_argv(const char *extra, GError **error)
{
    const char *command = g_getenv("DISTRO_INSTALL");
    g_autofree char *line = g_strdup_printf("%s %s",
        command && *command ? command : DEFAULT_COMMAND, extra);
    char **argv = NULL;
    if (!g_shell_parse_argv(line, NULL, &argv, error))
        return NULL;
    return argv;
}

/* ---- the form ----------------------------------------------------------- */

static GtkWidget *dim_label(const char *text)
{
    GtkWidget *label = gtk_label_new(text);
    gtk_label_set_xalign(GTK_LABEL(label), 0);
    gtk_label_set_line_wrap(GTK_LABEL(label), TRUE);
    gtk_label_set_width_chars(GTK_LABEL(label), 50);
    gtk_label_set_max_width_chars(GTK_LABEL(label), 60);
    gtk_style_context_add_class(gtk_widget_get_style_context(label), "dim-label");
    return label;
}

static GtkWidget *heading(const char *text)
{
    GtkWidget *label = gtk_label_new(NULL);
    g_autofree char *markup = g_markup_printf_escaped("<b>%s</b>", text);
    gtk_label_set_markup(GTK_LABEL(label), markup);
    gtk_label_set_xalign(GTK_LABEL(label), 0);
    gtk_widget_set_margin_top(label, 12);
    return label;
}

/* The same rule as distro-install, so the button says it before the script. */
static gboolean valid_hostname(const char *name)
{
    return g_regex_match_simple("^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$", name, 0, 0);
}

static GtkWidget *chosen_disk(void)
{
    for (GSList *l = app.disk_group; l; l = l->next)
        if (gtk_toggle_button_get_active(l->data) && gtk_widget_get_sensitive(l->data))
            return l->data;
    return NULL;
}

static void update_form(void)
{
    const char *host = gtk_entry_get_text(GTK_ENTRY(app.hostname));
    const char *pw = gtk_entry_get_text(GTK_ENTRY(app.password));
    const char *again = gtk_entry_get_text(GTK_ENTRY(app.again));
    const char *hint = "";
    if (!chosen_disk())
        hint = T("Choose the disk to install on.", "Scegli il disco su cui installare.");
    else if (!valid_hostname(host))
        hint = T("The name of the PC: letters, digits and dashes, no dash at the ends.",
                 "Il nome del PC: lettere, cifre e trattini, ma non all'inizio o alla fine.");
    else if (!*pw)
        hint = T("Choose a password: it is the one sudo will ask.",
                 "Scegli una password: è quella che chiederà sudo.");
    else if (strcmp(pw, again) != 0)
        hint = T("The two passwords differ.", "Le due password sono diverse.");
    gtk_label_set_text(GTK_LABEL(app.hint), hint);
    gtk_widget_set_sensitive(app.install, *hint == '\0');
}

static void on_form_changed(void) { update_form(); }

static void destroy_child(GtkWidget *w, gpointer data)
{
    (void)data;
    gtk_widget_destroy(w);
}

static void load_disks(void)
{
    gtk_container_foreach(GTK_CONTAINER(app.disks_box), destroy_child, NULL);
    app.disk_group = NULL;
    g_autoptr(GError) error = NULL;
    g_auto(GStrv) argv = command_argv("--list", &error);
    g_autofree char *out = NULL, *err = NULL;
    int status = 0;
    if (argv && !g_spawn_sync(NULL, argv, NULL, G_SPAWN_SEARCH_PATH, NULL, NULL,
                              &out, &err, &status, &error))
        g_clear_pointer(&out, g_free);
    if (argv && out && !g_spawn_check_wait_status(status, NULL)) {
        g_free(out);
        out = NULL;
    }
    /* Why the list could not be read, in the words of whoever refused. */
    g_autofree char *why = g_strdup(error ? error->message : err && *err ? err : "");
    g_strstrip(why);
    if (strchr(why, '\n'))
        *strchr(why, '\n') = '\0';
    int usable = 0, shown = 0;
    g_auto(GStrv) lines = g_strsplit(out ? out : "", "\n", -1);
    for (int i = 0; lines[i]; i++) {
        g_auto(GStrv) f = g_strsplit(lines[i], "\t", 5);
        if (g_strv_length(f) < 5)
            continue;
        gboolean used = strcmp(f[3], "1") == 0;
        g_autofree char *text = g_strdup_printf("/dev/%s   %s   %s%s", f[0], f[1],
            *f[2] ? f[2] : "", used ? T("   (in use: unmount it first)", "   (in uso: prima va smontato)") : "");
        GtkWidget *radio = gtk_radio_button_new_with_label(app.disk_group, text);
        app.disk_group = gtk_radio_button_get_group(GTK_RADIO_BUTTON(radio));
        g_object_set_data_full(G_OBJECT(radio), "disk", g_strdup_printf("/dev/%s", f[0]), g_free);
        g_object_set_data_full(G_OBJECT(radio), "disk-id", g_strdup(f[4]), g_free);
        g_autofree char *wname = g_strdup_printf("disk-%s", f[0]);
        gtk_widget_set_name(radio, wname);
        gtk_widget_set_sensitive(radio, !used);
        g_signal_connect(radio, "toggled", G_CALLBACK(on_form_changed), NULL);
        gtk_box_pack_start(GTK_BOX(app.disks_box), radio, FALSE, FALSE, 0);
        shown++;
        if (!used)
            usable++;
    }
    /* No disk chosen by default: erasing one must be a choice. A hidden extra
     * radio keeps the group without an active real disk. */
    if (shown) {
        GtkWidget *none = gtk_radio_button_new(app.disk_group);
        app.disk_group = gtk_radio_button_get_group(GTK_RADIO_BUTTON(none));
        gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(none), TRUE);
        gtk_widget_set_sensitive(none, FALSE);
        gtk_widget_set_no_show_all(none, TRUE);
        gtk_box_pack_start(GTK_BOX(app.disks_box), none, FALSE, FALSE, 0);
    }
    gtk_widget_show_all(app.disks_box);
    if (!out) {
        g_autofree char *text = g_strdup_printf(
            T("The disks could not be read%s%s. This works only in the live system started from the ISO.",
              "I dischi non si riescono a leggere%s%s. Funziona solo nel sistema live avviato dalla ISO."),
            *why ? ": " : "", why);
        gtk_label_set_text(GTK_LABEL(app.no_disks), text);
    }
    else if (!usable)
        gtk_label_set_text(GTK_LABEL(app.no_disks),
            T("No disk to install on. The disk this live system came from is never offered.",
              "Nessun disco su cui installare. Quello da cui è partito il sistema live non viene mai proposto."));
    else
        gtk_label_set_text(GTK_LABEL(app.no_disks), "");
    gtk_widget_set_visible(app.no_disks, !out || !usable);
    update_form();
}

static char *live_user(void)
{
    g_autofree char *passwd = NULL;
    if (g_file_get_contents("/etc/passwd", &passwd, NULL, NULL)) {
        g_auto(GStrv) lines = g_strsplit(passwd, "\n", -1);
        for (int i = 0; lines[i]; i++) {
            g_auto(GStrv) f = g_strsplit(lines[i], ":", 4);
            if (g_strv_length(f) >= 3 && strcmp(f[2], "1000") == 0)
                return g_strdup(f[0]);
        }
    }
    return g_strdup(g_get_user_name());
}

static GtkWidget *password_entry(const char *name)
{
    GtkWidget *entry = gtk_entry_new();
    gtk_widget_set_name(entry, name);
    gtk_entry_set_visibility(GTK_ENTRY(entry), FALSE);
    gtk_entry_set_input_purpose(GTK_ENTRY(entry), GTK_INPUT_PURPOSE_PASSWORD);
    g_signal_connect(entry, "changed", G_CALLBACK(on_form_changed), NULL);
    return entry;
}

static void on_install(void);

static GtkWidget *form_page(void)
{
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 6);
    gtk_container_set_border_width(GTK_CONTAINER(box), 18);

    gtk_box_pack_start(GTK_BOX(box), dim_label(T(
        "Copies the system of the live medium (not the changes made in this session) to a "
        "disk, which then starts by itself.",
        "Copia il sistema del supporto live (non le modifiche fatte in questa sessione) su un "
        "disco, che poi si avvia da solo.")), FALSE, FALSE, 0);

    /* The window must stay short: on the dms desktop the dock covers the
     * bottom of the screen. Hence "Look again" beside the heading. */
    GtkWidget *disk_row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 12);
    gtk_box_pack_start(GTK_BOX(disk_row), heading(T("Disk", "Disco")), TRUE, TRUE, 0);
    GtkWidget *rescan = gtk_button_new_with_mnemonic(T("_Look again", "_Cerca ancora"));
    gtk_widget_set_name(rescan, "rescan");
    gtk_widget_set_valign(rescan, GTK_ALIGN_END);
    g_signal_connect(rescan, "clicked", G_CALLBACK(load_disks), NULL);
    gtk_box_pack_end(GTK_BOX(disk_row), rescan, FALSE, FALSE, 0);
    gtk_box_pack_start(GTK_BOX(box), disk_row, FALSE, FALSE, 0);
    gtk_box_pack_start(GTK_BOX(box), dim_label(T(
        "The whole disk is erased: other systems and files on it are lost.",
        "Il disco viene cancellato tutto: gli altri sistemi e i file che contiene vanno persi.")),
        FALSE, FALSE, 0);
    app.disks_box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 2);
    gtk_box_pack_start(GTK_BOX(box), app.disks_box, FALSE, FALSE, 0);
    app.no_disks = gtk_label_new("");
    gtk_widget_set_name(app.no_disks, "no-disks");
    gtk_label_set_xalign(GTK_LABEL(app.no_disks), 0);
    gtk_label_set_line_wrap(GTK_LABEL(app.no_disks), TRUE);
    gtk_widget_set_no_show_all(app.no_disks, TRUE);
    gtk_box_pack_start(GTK_BOX(box), app.no_disks, FALSE, FALSE, 0);

    gtk_box_pack_start(GTK_BOX(box), heading(T("This computer", "Questo computer")), FALSE, FALSE, 0);
    GtkWidget *grid = gtk_grid_new();
    gtk_grid_set_row_spacing(GTK_GRID(grid), 6);
    gtk_grid_set_column_spacing(GTK_GRID(grid), 12);
    app.hostname = gtk_entry_new();
    gtk_widget_set_name(app.hostname, "hostname");
    g_autofree char *host = NULL;
    if (g_file_get_contents("/etc/hostname", &host, NULL, NULL))
        gtk_entry_set_text(GTK_ENTRY(app.hostname), g_strstrip(host));
    g_signal_connect(app.hostname, "changed", G_CALLBACK(on_form_changed), NULL);
    app.password = password_entry("password");
    app.again = password_entry("password-again");
    g_autofree char *user_text = g_strdup_printf(T("%s (it stays the same)", "%s (resta lo stesso)"), app.user);
    const char *labels[] = { T("_Name", "_Nome"), T("User", "Utente"), "_Password", T("_Again", "_Ripeti") };
    GtkWidget *fields[] = { app.hostname, gtk_label_new(user_text), app.password, app.again };
    gtk_label_set_xalign(GTK_LABEL(fields[1]), 0);
    for (int i = 0; i < 4; i++) {
        GtkWidget *l = gtk_label_new_with_mnemonic(labels[i]);
        gtk_label_set_xalign(GTK_LABEL(l), 1);
        if (GTK_IS_ENTRY(fields[i]))
            gtk_label_set_mnemonic_widget(GTK_LABEL(l), fields[i]);
        gtk_widget_set_hexpand(fields[i], TRUE);
        gtk_grid_attach(GTK_GRID(grid), l, 0, i, 1, 1);
        gtk_grid_attach(GTK_GRID(grid), fields[i], 1, i, 1, 1);
    }
    gtk_box_pack_start(GTK_BOX(box), grid, FALSE, FALSE, 0);
    gtk_box_pack_start(GTK_BOX(box), dim_label(T(
        "From now on sudo asks for this password.",
        "Da qui in poi sudo chiede questa password.")), FALSE, FALSE, 0);
    app.autologin = gtk_check_button_new_with_mnemonic(T(
        "Log in _automatically at start (otherwise the password is asked)",
        "Entra _automaticamente all'avvio (altrimenti viene chiesta la password)"));
    gtk_widget_set_name(app.autologin, "autologin");
    gtk_box_pack_start(GTK_BOX(box), app.autologin, FALSE, FALSE, 0);

    GtkWidget *bottom = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 12);
    gtk_widget_set_margin_top(bottom, 12);
    app.hint = gtk_label_new("");
    gtk_widget_set_name(app.hint, "hint");
    gtk_label_set_xalign(GTK_LABEL(app.hint), 0);
    gtk_label_set_line_wrap(GTK_LABEL(app.hint), TRUE);
    gtk_box_pack_start(GTK_BOX(bottom), app.hint, TRUE, TRUE, 0);
    app.install = gtk_button_new_with_mnemonic(T("_Install…", "_Installa…"));
    gtk_widget_set_name(app.install, "install");
    gtk_style_context_add_class(gtk_widget_get_style_context(app.install), "destructive-action");
    g_signal_connect(app.install, "clicked", G_CALLBACK(on_install), NULL);
    gtk_box_pack_end(GTK_BOX(bottom), app.install, FALSE, FALSE, 0);
    gtk_box_pack_end(GTK_BOX(box), bottom, FALSE, FALSE, 0);
    return box;
}

/* ---- the work ----------------------------------------------------------- */

static void append_log(const char *text)
{
    GtkTextIter end;
    gtk_text_buffer_get_end_iter(app.log, &end);
    gtk_text_buffer_insert(app.log, &end, text, -1);
    gtk_text_buffer_get_end_iter(app.log, &end);
    gtk_text_view_scroll_to_iter(GTK_TEXT_VIEW(app.log_view), &end, 0, FALSE, 0, 0);
}

static gboolean on_pulse(gpointer data)
{
    (void)data;
    if (!app.copying)
        gtk_progress_bar_pulse(GTK_PROGRESS_BAR(app.progress));
    return G_SOURCE_CONTINUE;
}

/* The steps distro-install prints, for the label above the bar. The log
 * keeps its own words, which are English: they are what one looks up. A step
 * that is not here is shown as it comes (the tests look for one). */
static char *step_text(const char *step)
{
    static const struct { const char *en, *it; } steps[] = {
        { "^Checking (\\S+)$", "Controllo di \\1" },
        { "^Erasing (\\S+) and making the partitions$", "Cancellazione di \\1 e nuove partizioni" },
        { "^Copying the system (\\(.*\\))$", "Copia del sistema \\1" },
        { "^Settings$", "Impostazioni" },
        { "^Boot loader \\(UEFI and BIOS\\)$", "Programma di avvio (UEFI e BIOS)" },
        { "^Done: .*$", "Fatto" },
    };
    for (gsize i = 0; italian() && i < G_N_ELEMENTS(steps); i++) {
        g_autoptr(GRegex) re = g_regex_new(steps[i].en, 0, 0, NULL);
        if (g_regex_match(re, step, 0, NULL))
            return g_regex_replace(re, step, -1, 0, steps[i].it, 0, NULL);
    }
    return g_strdup(step);
}

/* One line of output: "==> step" names the step; while copying, rsync
 * rewrites one line with \r and its percentage. */
static void take_line(const char *line, gboolean rewritten)
{
    if (g_str_has_prefix(line, "==> ")) {
        g_autofree char *step = step_text(line + 4);
        gtk_label_set_text(GTK_LABEL(app.step), step);
        app.copying = g_str_has_prefix(line + 4, "Copying");
        if (g_str_has_prefix(line + 4, "Erasing"))
            app.erased = TRUE;
        if (app.copying) {
            gtk_progress_bar_set_fraction(GTK_PROGRESS_BAR(app.progress), 0);
            gtk_progress_bar_set_show_text(GTK_PROGRESS_BAR(app.progress), TRUE);
        } else {
            gtk_progress_bar_set_show_text(GTK_PROGRESS_BAR(app.progress), FALSE);
        }
    }
    if (app.copying) {
        static GRegex *percent;
        g_autoptr(GMatchInfo) m = NULL;
        if (!percent)
            percent = g_regex_new("\\s(\\d{1,3})%(\\s|$)", 0, 0, NULL);
        if (g_regex_match(percent, line, 0, &m)) {
            g_autofree char *pc = g_match_info_fetch(m, 1);
            int n = MIN(atoi(pc), 100);
            gtk_progress_bar_set_fraction(GTK_PROGRESS_BAR(app.progress), n / 100.0);
            g_autofree char *t = g_strdup_printf("%d%%", n);
            gtk_progress_bar_set_text(GTK_PROGRESS_BAR(app.progress), t);
        }
    }
    /* The log keeps the lines, not every rewrite of the percentage. */
    g_autofree char *bare = g_strstrip(g_strdup(line));
    if (!rewritten && *bare != '\0') {
        g_autofree char *with_nl = g_strconcat(line, "\n", NULL);
        append_log(with_nl);
        g_free(app.last_line);
        app.last_line = g_strdup(line);
    }
}

static void finish(int status);

/* The end comes when both the output has ended and the process has exited,
 * in whichever order: the last line read is the reason given on failure. */
static void one_part_done(void)
{
    if (--app.waiting == 0)
        finish(app.exit_status);
}

static void on_read(GObject *source, GAsyncResult *res, gpointer data)
{
    (void)data;
    g_autoptr(GError) error = NULL;
    g_autoptr(GBytes) bytes = g_input_stream_read_bytes_finish(G_INPUT_STREAM(source), res, &error);
    gsize n = bytes ? g_bytes_get_size(bytes) : 0;
    if (n == 0) {
        if (app.pending->len)
            take_line(app.pending->str, FALSE);
        g_string_truncate(app.pending, 0);
        if (error)
            take_line(error->message, FALSE);
        one_part_done();
        return;
    }
    const char *p = g_bytes_get_data(bytes, NULL);
    for (gsize i = 0; i < n; i++) {
        if (p[i] == '\n' || p[i] == '\r') {
            take_line(app.pending->str, p[i] == '\r');
            g_string_truncate(app.pending, 0);
        } else {
            g_string_append_c(app.pending, p[i]);
        }
    }
    g_input_stream_read_bytes_async(G_INPUT_STREAM(source), 4096, G_PRIORITY_DEFAULT, NULL, on_read, NULL);
}

static void on_done(GObject *source, GAsyncResult *res, gpointer data)
{
    (void)data;
    GSubprocess *proc = G_SUBPROCESS(source);
    g_autoptr(GError) error = NULL;
    int status = 1;
    if (g_subprocess_wait_finish(proc, res, &error))
        status = g_subprocess_get_if_exited(proc) ? g_subprocess_get_exit_status(proc) : 1;
    else
        append_log(error->message);
    g_object_unref(proc);
    app.exit_status = status;
    one_part_done();
}

/* The question is a page of this window, not a dialog of its own: some
 * compositors (niri, with the window floating) did not show the dialog. */
static void on_install(void)
{
    GtkWidget *radio = chosen_disk();
    if (!radio)
        return;
    const char *disk = g_object_get_data(G_OBJECT(radio), "disk");
    g_autofree char *title = g_markup_printf_escaped(T("<big><b>Erase %s and install?</b></big>",
                                                       "<big><b>Cancellare %s e installare?</b></big>"), disk);
    gtk_label_set_markup(GTK_LABEL(app.confirm_title), title);
    g_autofree char *text = g_strdup_printf(
        T("%s\n\nEverything on this disk is lost. This cannot be undone.",
          "%s\n\nTutto quello che c'è su questo disco va perso. Non si può tornare indietro."),
        gtk_button_get_label(GTK_BUTTON(radio)));
    gtk_label_set_text(GTK_LABEL(app.confirm_text), text);
    gtk_stack_set_visible_child_name(GTK_STACK(app.stack), "confirm");
}

static void on_cancel(void)
{
    gtk_stack_set_visible_child_name(GTK_STACK(app.stack), "form");
}

static void on_erase(void)
{
    GtkWidget *radio = chosen_disk();
    if (!radio)
        return;
    const char *disk = g_object_get_data(G_OBJECT(radio), "disk");
    const char *disk_id = g_object_get_data(G_OBJECT(radio), "disk-id");

    /* The password goes in a file only this user can read, gone at the end;
     * never on the command line, where every process could see it. */
    g_autoptr(GError) error = NULL;
    gtk_stack_set_visible_child_name(GTK_STACK(app.stack), "work");
    /* XDG_RUNTIME_DIR is in RAM and this user's only; GLib would fall back
     * to a folder on disk without it, so then /tmp, in RAM on the live system. */
    const char *runtime = g_getenv("XDG_RUNTIME_DIR");
    app.password_file = g_build_filename(runtime && *runtime ? runtime : g_get_tmp_dir(),
                                         "distro-install-XXXXXX", NULL);
    int fd = g_mkstemp_full(app.password_file, O_RDWR, 0600);
    const char *pw = gtk_entry_get_text(GTK_ENTRY(app.password));
    if (fd < 0 || write(fd, pw, strlen(pw)) != (ssize_t)strlen(pw) || write(fd, "\n", 1) != 1) {
        if (fd >= 0)
            close(fd);
        take_line(T("The password could not be passed on to the installer.",
                    "La password non è arrivata all'installatore."), FALSE);
        finish(1);
        return;
    }
    close(fd);
    /* From here the password is in the file only. */
    gtk_entry_set_text(GTK_ENTRY(app.password), "");
    gtk_entry_set_text(GTK_ENTRY(app.again), "");

    g_autofree char *q_disk = g_shell_quote(disk);
    g_autofree char *q_host = g_shell_quote(gtk_entry_get_text(GTK_ENTRY(app.hostname)));
    g_autofree char *q_pw = g_shell_quote(app.password_file);
    g_autofree char *q_id = g_shell_quote(disk_id ? disk_id : "");
    g_autofree char *extra = g_strdup_printf("--disk %s --expect-id %s --hostname %s --password-file %s%s --yes",
        q_disk, q_id, q_host, q_pw,
        gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(app.autologin)) ? " --autologin" : "");
    g_auto(GStrv) argv = command_argv(extra, &error);
    GSubprocess *proc = argv ? g_subprocess_newv((const char *const *)argv,
        G_SUBPROCESS_FLAGS_STDOUT_PIPE | G_SUBPROCESS_FLAGS_STDERR_MERGE, &error) : NULL;
    if (!proc) {
        take_line(error ? error->message : T("distro-install could not be started.",
                                             "distro-install non è partito."), FALSE);
        finish(1);
        return;
    }
    app.running = TRUE;
    app.waiting = 2;
    app.pulse = g_timeout_add(120, on_pulse, NULL);
    g_input_stream_read_bytes_async(g_subprocess_get_stdout_pipe(proc), 4096,
                                    G_PRIORITY_DEFAULT, NULL, on_read, NULL);
    g_subprocess_wait_async(proc, NULL, on_done, NULL);
}

static GtkWidget *confirm_page(void)
{
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 12);
    gtk_container_set_border_width(GTK_CONTAINER(box), 18);
    GtkWidget *icon = gtk_image_new_from_icon_name("dialog-warning-symbolic", GTK_ICON_SIZE_DIALOG);
    gtk_widget_set_margin_top(icon, 40);
    gtk_box_pack_start(GTK_BOX(box), icon, FALSE, FALSE, 0);
    app.confirm_title = gtk_label_new("");
    gtk_widget_set_name(app.confirm_title, "confirm-title");
    gtk_box_pack_start(GTK_BOX(box), app.confirm_title, FALSE, FALSE, 0);
    app.confirm_text = gtk_label_new("");
    gtk_widget_set_name(app.confirm_text, "confirm-text");
    gtk_label_set_justify(GTK_LABEL(app.confirm_text), GTK_JUSTIFY_CENTER);
    gtk_label_set_line_wrap(GTK_LABEL(app.confirm_text), TRUE);
    gtk_box_pack_start(GTK_BOX(box), app.confirm_text, FALSE, FALSE, 0);
    GtkWidget *buttons = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 12);
    gtk_widget_set_halign(buttons, GTK_ALIGN_END);
    GtkWidget *cancel = gtk_button_new_with_mnemonic(T("_Cancel", "_Annulla"));
    gtk_widget_set_name(cancel, "cancel");
    g_signal_connect(cancel, "clicked", G_CALLBACK(on_cancel), NULL);
    app.erase = gtk_button_new_with_mnemonic(T("_Erase and install", "_Cancella e installa"));
    gtk_widget_set_name(app.erase, "erase");
    gtk_style_context_add_class(gtk_widget_get_style_context(app.erase), "destructive-action");
    g_signal_connect(app.erase, "clicked", G_CALLBACK(on_erase), NULL);
    gtk_box_pack_end(GTK_BOX(buttons), app.erase, FALSE, FALSE, 0);
    gtk_box_pack_end(GTK_BOX(buttons), cancel, FALSE, FALSE, 0);
    gtk_box_pack_end(GTK_BOX(box), buttons, FALSE, FALSE, 0);
    return box;
}

static GtkWidget *work_page(void)
{
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 8);
    gtk_container_set_border_width(GTK_CONTAINER(box), 18);
    app.step = gtk_label_new(T("Starting", "Avvio"));
    gtk_widget_set_name(app.step, "step");
    gtk_label_set_xalign(GTK_LABEL(app.step), 0);
    gtk_label_set_ellipsize(GTK_LABEL(app.step), PANGO_ELLIPSIZE_END);
    gtk_box_pack_start(GTK_BOX(box), app.step, FALSE, FALSE, 0);
    app.progress = gtk_progress_bar_new();
    gtk_widget_set_name(app.progress, "progress");
    gtk_box_pack_start(GTK_BOX(box), app.progress, FALSE, FALSE, 0);
    app.work_note = dim_label(T("Do not switch off the computer. The copy takes a few minutes.",
                                "Non spegnere il computer. La copia dura qualche minuto."));
    gtk_widget_set_name(app.work_note, "work-note");
    gtk_box_pack_start(GTK_BOX(box), app.work_note, FALSE, FALSE, 0);
    app.log = gtk_text_buffer_new(NULL);
    app.log_view = gtk_text_view_new_with_buffer(app.log);
    gtk_widget_set_name(app.log_view, "log");
    gtk_text_view_set_editable(GTK_TEXT_VIEW(app.log_view), FALSE);
    gtk_text_view_set_monospace(GTK_TEXT_VIEW(app.log_view), TRUE);
    gtk_text_view_set_wrap_mode(GTK_TEXT_VIEW(app.log_view), GTK_WRAP_CHAR);
    GtkWidget *scroll = gtk_scrolled_window_new(NULL, NULL);
    gtk_widget_set_vexpand(scroll, TRUE);
    gtk_container_add(GTK_CONTAINER(scroll), app.log_view);
    app.details = gtk_expander_new_with_mnemonic(T("_Details", "_Dettagli"));
    gtk_widget_set_name(app.details, "details");
    gtk_container_add(GTK_CONTAINER(app.details), scroll);
    gtk_widget_set_vexpand(app.details, TRUE);
    gtk_box_pack_start(GTK_BOX(box), app.details, TRUE, TRUE, 0);

    /* the end, shown in place of the step */
    app.result_title = gtk_label_new("");
    gtk_widget_set_name(app.result_title, "result");
    gtk_label_set_xalign(GTK_LABEL(app.result_title), 0);
    gtk_widget_set_no_show_all(app.result_title, TRUE);
    gtk_box_pack_start(GTK_BOX(box), app.result_title, FALSE, FALSE, 0);
    gtk_box_reorder_child(GTK_BOX(box), app.result_title, 0);
    app.result_text = dim_label("");
    gtk_widget_set_name(app.result_text, "result-text");
    gtk_widget_set_no_show_all(app.result_text, TRUE);
    gtk_box_pack_start(GTK_BOX(box), app.result_text, FALSE, FALSE, 0);
    gtk_box_reorder_child(GTK_BOX(box), app.result_text, 1);

    GtkWidget *buttons = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 12);
    gtk_widget_set_halign(buttons, GTK_ALIGN_END);
    app.poweroff = gtk_button_new_with_mnemonic(T("_Switch off now", "_Spegni adesso"));
    gtk_widget_set_name(app.poweroff, "poweroff");
    gtk_style_context_add_class(gtk_widget_get_style_context(app.poweroff), "suggested-action");
    gtk_widget_set_no_show_all(app.poweroff, TRUE);
    gtk_box_pack_end(GTK_BOX(buttons), app.poweroff, FALSE, FALSE, 0);
    gtk_box_pack_end(GTK_BOX(box), buttons, FALSE, FALSE, 0);
    return box;
}

/* POWEROFF names the command (the tests); it is waited for, so that a
 * refusal (an inhibitor, a missing permission) is shown, not lost. */
static void on_poweroff(void)
{
    const char *command = g_getenv("POWEROFF");
    g_autoptr(GError) error = NULL;
    g_auto(GStrv) argv = NULL;
    g_autofree char *err = NULL;
    int status = 0;
    gtk_widget_set_sensitive(app.poweroff, FALSE);
    if (!g_shell_parse_argv(command && *command ? command : "systemctl poweroff", NULL, &argv, &error)
        || !g_spawn_sync(NULL, argv, NULL, G_SPAWN_SEARCH_PATH | G_SPAWN_STDOUT_TO_DEV_NULL,
                         NULL, NULL, NULL, &err, &status, &error)
        || !g_spawn_check_wait_status(status, &error)) {
        g_autofree char *text = g_strdup_printf(
            T("The computer could not be switched off (%s%s%s). Switch it off from the menu, then "
              "take out the live medium.",
              "Il computer non si è spento (%s%s%s). Spegnilo dal menu, poi togli il supporto live."),
            error ? error->message : "", err && *err ? ": " : "", err ? g_strstrip(err) : "");
        gtk_label_set_text(GTK_LABEL(app.result_text), text);
        gtk_widget_set_sensitive(app.poweroff, TRUE);
    }
}

static void finish(int status)
{
    app.running = FALSE;
    app.exit_status = status;
    if (app.pulse) {
        g_source_remove(app.pulse);
        app.pulse = 0;
    }
    if (app.password_file) {
        g_unlink(app.password_file);
        g_clear_pointer(&app.password_file, g_free);
    }
    gtk_widget_hide(app.step);
    gtk_widget_hide(app.progress);
    gtk_widget_hide(app.work_note);
    gtk_widget_show(app.result_title);
    gtk_widget_show(app.result_text);
    if (status == 0) {
        gtk_label_set_markup(GTK_LABEL(app.result_title), T("<big><b>Installed</b></big>",
                                                                "<big><b>Installato</b></big>"));
        gtk_label_set_text(GTK_LABEL(app.result_text), T(
            "Switch off the computer, take out the USB stick or DVD, then switch it on: "
            "it starts from its disk.",
            "Spegni il computer, togli la chiavetta o il DVD, poi riaccendilo: parte dal suo disco."));
        gtk_widget_show(app.poweroff);
        g_signal_connect(app.poweroff, "clicked", G_CALLBACK(on_poweroff), NULL);
    } else {
        gtk_label_set_markup(GTK_LABEL(app.result_title), T("<big><b>Not installed</b></big>",
                                                                "<big><b>Non installato</b></big>"));
        /* Whether the disk was touched: the step "Erasing" marks the point. */
        g_autofree char *text = g_strdup_printf(
            T("%s\n\n%s The details below say where it stopped.",
              "%s\n\n%s I dettagli qui sotto dicono dove si è fermato."),
            app.last_line ? app.last_line : T("distro-install stopped.", "distro-install si è fermato."),
            app.erased ? T("The disk was erased, but the installation did not finish: it does not "
                           "start. Install again, or put back what it held from a backup.",
                           "Il disco è stato cancellato, ma l'installazione non è finita: non si "
                           "avvia. Installa di nuovo, o rimetti quello che conteneva da una copia.")
                       : T("Nothing was written: the disk is as it was.",
                           "Non è stato scritto niente: il disco è com'era."));
        gtk_label_set_text(GTK_LABEL(app.result_text), text);
        gtk_expander_set_expanded(GTK_EXPANDER(app.details), TRUE);
    }
}

/* Closing the window in the middle would leave a disk half written. */
static gboolean on_delete(void)
{
    return app.running;
}

static void on_activate(GtkApplication *gtk_app)
{
    /* One window: a second click on the icon brings this one forward. */
    if (app.window) {
        gtk_window_present(GTK_WINDOW(app.window));
        return;
    }
    app.user = live_user();
    app.pending = g_string_new(NULL);
    app.window = gtk_application_window_new(gtk_app);
    gtk_window_set_title(GTK_WINDOW(app.window), T("Install to disk", "Installa sul disco"));
    gtk_window_set_icon_name(GTK_WINDOW(app.window), "distro-install");
    gtk_window_set_default_size(GTK_WINDOW(app.window), 640, 520);
    g_signal_connect(app.window, "delete-event", G_CALLBACK(on_delete), NULL);
    app.stack = gtk_stack_new();
    gtk_stack_set_transition_type(GTK_STACK(app.stack), GTK_STACK_TRANSITION_TYPE_CROSSFADE);
    gtk_stack_add_named(GTK_STACK(app.stack), form_page(), "form");
    gtk_stack_add_named(GTK_STACK(app.stack), confirm_page(), "confirm");
    gtk_stack_add_named(GTK_STACK(app.stack), work_page(), "work");
    gtk_container_add(GTK_CONTAINER(app.window), app.stack);
    gtk_widget_show_all(app.window);
    load_disks();
}

#ifndef DISTRO_INSTALL_GTK_NO_MAIN
int main(int argc, char **argv)
{
    GtkApplication *gtk_app = gtk_application_new("it.manzolo.DistroInstall", G_APPLICATION_DEFAULT_FLAGS);
    g_signal_connect(gtk_app, "activate", G_CALLBACK(on_activate), NULL);
    int status = g_application_run(G_APPLICATION(gtk_app), argc, argv);
    g_object_unref(gtk_app);
    return status;
}
#endif
