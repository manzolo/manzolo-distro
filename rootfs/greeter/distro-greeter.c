/* distro-greeter: the login window of the graphical profiles.
 *
 * greetd starts it, alone on the screen inside cage (distro-greeter-session);
 * it asks greetd, through the socket named by $GREETD_SOCK, to open the
 * session of the chosen user with the password typed here. The user is
 * already chosen: the first person of /etc/passwd (uid 1000 and up, with a
 * shell); with more than one, a list. Power off and Restart are here too.
 *
 * greetd's protocol: a 32-bit length in the machine's byte order, then JSON.
 *   create_session {username}            -> auth_message | success | error
 *   post_auth_message_response {response} -> the same
 *   start_session {cmd, env}             -> success | error
 *   cancel_session                        -> success
 *
 * Environment: DISTRO_SESSION (the command of the session, default
 * /usr/local/bin/distro-session), POWEROFF and REBOOT (default systemctl),
 * DISTRO_GREETER_BACKGROUND (the picture behind), DISTRO_GREETER_LOGO.
 */
#include <gtk/gtk.h>
#include <json-glib/json-glib.h>
#include <gio/gunixsocketaddress.h>
#include <pwd.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>

static const char *passwd_file = "/etc/passwd";

typedef struct {
    GtkWidget *window, *users, *user_label, *password, *login, *message, *spinner;
    GPtrArray *names;      /* user names, in the order shown */
    gboolean busy;
    gboolean done;         /* the session was started: the greeter ends */
} App;

static App app;

/* Italian if the system speaks it, English otherwise. */
static gboolean italian(void)
{
    const char *l = g_getenv("LANG");
    return l && g_str_has_prefix(l, "it");
}
#define T(en, it) (italian() ? (it) : (en))

/* ---- the users ---------------------------------------------------------- */

static gboolean is_person(const struct passwd *pw)
{
    if (pw->pw_uid < 1000 || pw->pw_uid >= 60000) return FALSE;
    if (!pw->pw_shell || !*pw->pw_shell) return FALSE;
    return !g_str_has_suffix(pw->pw_shell, "nologin") && !g_str_has_suffix(pw->pw_shell, "/false");
}

/* The people of passwd_file, by uid: name and, for the list, a label. */
static void load_users(GPtrArray *names, GPtrArray *labels)
{
    FILE *f = fopen(passwd_file, "r");
    if (!f) return;
    GArray *uids = g_array_new(FALSE, FALSE, sizeof(uid_t));
    struct passwd *pw;
    while ((pw = fgetpwent(f))) {
        if (!is_person(pw)) continue;
        guint i = 0;
        while (i < uids->len && g_array_index(uids, uid_t, i) <= pw->pw_uid) i++;
        g_array_insert_val(uids, i, pw->pw_uid);
        char *full = g_strdup(pw->pw_gecos ? pw->pw_gecos : "");
        char *comma = strchr(full, ',');
        if (comma) *comma = 0;
        g_ptr_array_insert(names, i, g_strdup(pw->pw_name));
        g_ptr_array_insert(labels, i, *full ? g_strdup_printf("%s (%s)", full, pw->pw_name)
                                            : g_strdup(pw->pw_name));
        g_free(full);
    }
    fclose(f);
    g_array_free(uids, TRUE);
}

static const char *chosen_user(void)
{
    if (!app.names->len) return NULL;
    int i = app.users ? gtk_combo_box_get_active(GTK_COMBO_BOX(app.users)) : 0;
    return i >= 0 && (guint)i < app.names->len ? g_ptr_array_index(app.names, i) : NULL;
}

/* ---- greetd ------------------------------------------------------------- */

static gboolean send_msg(GSocketConnection *c, JsonBuilder *b, GError **err)
{
    JsonGenerator *g = json_generator_new();
    JsonNode *root = json_builder_get_root(b);
    json_generator_set_root(g, root);
    gsize len;
    char *text = json_generator_to_data(g, &len);
    uint32_t n = (uint32_t)len;
    GOutputStream *out = g_io_stream_get_output_stream(G_IO_STREAM(c));
    gboolean ok = g_output_stream_write_all(out, &n, 4, NULL, NULL, err)
               && g_output_stream_write_all(out, text, len, NULL, NULL, err);
    if (text) memset(text, 0, len); /* it may hold the password */
    g_free(text);
    json_node_unref(root);
    g_object_unref(g);
    g_object_unref(b);
    return ok;
}

static JsonObject *recv_msg(GSocketConnection *c, JsonParser **keep, GError **err)
{
    GInputStream *in = g_io_stream_get_input_stream(G_IO_STREAM(c));
    uint32_t n;
    gsize got;
    if (!g_input_stream_read_all(in, &n, 4, &got, NULL, err)) return NULL;
    if (got != 4 || n == 0 || n > 1 << 20) {
        g_set_error(err, G_IO_ERROR, G_IO_ERROR_FAILED, "greetd closed the connection");
        return NULL;
    }
    char *buf = g_malloc(n + 1);
    if (!g_input_stream_read_all(in, buf, n, &got, NULL, err) || got != n) {
        g_free(buf);
        if (err && !*err) g_set_error(err, G_IO_ERROR, G_IO_ERROR_FAILED, "short answer from greetd");
        return NULL;
    }
    buf[n] = 0;
    *keep = json_parser_new();
    gboolean ok = json_parser_load_from_data(*keep, buf, n, err);
    g_free(buf);
    if (!ok) return NULL;
    JsonNode *root = json_parser_get_root(*keep);
    if (!root || !JSON_NODE_HOLDS_OBJECT(root)) {
        g_set_error(err, G_IO_ERROR, G_IO_ERROR_FAILED, "unexpected answer from greetd");
        return NULL;
    }
    return json_node_get_object(root);
}

static JsonBuilder *msg(const char *type)
{
    JsonBuilder *b = json_builder_new();
    json_builder_begin_object(b);
    json_builder_set_member_name(b, "type");
    json_builder_add_string_value(b, type);
    return b;
}

static JsonBuilder *end(JsonBuilder *b)
{
    json_builder_end_object(b);
    return b;
}

typedef struct {
    char *user, *password, *session;
    gboolean ok;
    gboolean wrong;        /* greetd said: authentication failed */
    char *text;            /* what to show */
} Attempt;

static void attempt_free(Attempt *a)
{
    g_free(a->user);
    if (a->password) memset(a->password, 0, strlen(a->password));
    g_free(a->password);
    g_free(a->session);
    g_free(a->text);
    g_free(a);
}

static void add_text(GString *s, const char *t)
{
    if (!t || !*t) return;
    if (s->len) g_string_append_c(s, '\n');
    g_string_append(s, t);
}

/* In a thread: the whole exchange, blocking (a wrong password makes PAM
 * wait a couple of seconds; the window stays alive meanwhile). */
static void log_in_thread(GTask *task, gpointer src, gpointer data, GCancellable *cancel)
{
    (void)src; (void)cancel;
    Attempt *a = data;
    GError *err = NULL;
    GString *info = g_string_new(NULL);
    const char *path = g_getenv("GREETD_SOCK");
    GSocketConnection *c = NULL;
    gboolean in_session = FALSE, answered = FALSE;

    if (!path) {
        a->text = g_strdup(T("greetd is not running this window (no GREETD_SOCK).",
                             "Questa finestra non è avviata da greetd (manca GREETD_SOCK)."));
        goto out;
    }
    GSocketClient *client = g_socket_client_new();
    GSocketAddress *addr = g_unix_socket_address_new(path);
    c = g_socket_client_connect(client, G_SOCKET_CONNECTABLE(addr), NULL, &err);
    g_object_unref(addr);
    g_object_unref(client);
    if (!c) goto out;

    JsonBuilder *b = msg("create_session");
    json_builder_set_member_name(b, "username");
    json_builder_add_string_value(b, a->user);
    if (!send_msg(c, end(b), &err)) goto out;
    in_session = TRUE;

    for (;;) {
        JsonParser *p = NULL;
        JsonObject *o = recv_msg(c, &p, &err);
        if (!o) { if (p) g_object_unref(p); goto out; }
        const char *type = json_object_get_string_member_with_default(o, "type", "");
        if (!strcmp(type, "auth_message")) {
            const char *kind = json_object_get_string_member_with_default(o, "auth_message_type", "");
            const char *text = json_object_get_string_member_with_default(o, "auth_message", "");
            b = msg("post_auth_message_response");
            if (!strcmp(kind, "secret") || !strcmp(kind, "visible")) {
                if (answered) {
                    /* A second question (a new password wanted): not here. */
                    a->text = g_strdup_printf("%s\n%s", text,
                        T("This login asks for more than the password: use a text console (Ctrl+Alt+F2).",
                          "Questo accesso chiede più della password: usa una console di testo (Ctrl+Alt+F2)."));
                    g_object_unref(b);
                    g_object_unref(p);
                    goto out;
                }
                json_builder_set_member_name(b, "response");
                json_builder_add_string_value(b, a->password);
                answered = TRUE;
            } else {
                add_text(info, text);
            }
            g_object_unref(p);
            if (!send_msg(c, end(b), &err)) goto out;
        } else if (!strcmp(type, "success")) {
            g_object_unref(p);
            if (a->ok) { in_session = FALSE; break; }   /* the session is starting */
            b = msg("start_session");
            json_builder_set_member_name(b, "cmd");
            json_builder_begin_array(b);
            json_builder_add_string_value(b, a->session);
            json_builder_end_array(b);
            /* logind's type of the session: a Wayland desktop, not a console */
            json_builder_set_member_name(b, "env");
            json_builder_begin_array(b);
            json_builder_add_string_value(b, "XDG_SESSION_TYPE=wayland");
            json_builder_end_array(b);
            if (!send_msg(c, end(b), &err)) goto out;
            a->ok = TRUE;
        } else if (!strcmp(type, "error")) {
            const char *kind = json_object_get_string_member_with_default(o, "error_type", "");
            const char *text = json_object_get_string_member_with_default(o, "description", "");
            if (!strcmp(kind, "auth_error")) {
                a->wrong = TRUE;
                add_text(info, T("Wrong password.", "Password errata."));
            } else {
                add_text(info, text && *text ? text : T("greetd refused.", "greetd ha rifiutato."));
            }
            a->ok = FALSE;
            g_object_unref(p);
            goto out;
        } else {
            g_object_unref(p);
            g_set_error(&err, G_IO_ERROR, G_IO_ERROR_FAILED, "unexpected answer from greetd: %s", type);
            goto out;
        }
    }

out:
    if (err) {
        a->ok = FALSE;
        add_text(info, err->message);
        g_error_free(err);
    }
    if (c && in_session && !a->ok) {
        /* Leave greetd ready for the next attempt. */
        GError *e2 = NULL;
        if (send_msg(c, end(msg("cancel_session")), &e2)) {
            JsonParser *p = NULL;
            recv_msg(c, &p, NULL);
            if (p) g_object_unref(p);
        }
        g_clear_error(&e2);
    }
    if (c) g_object_unref(c);
    if (!a->text) a->text = g_string_free(info, FALSE);
    else g_string_free(info, TRUE);
    g_task_return_boolean(task, a->ok);
}

/* ---- the window --------------------------------------------------------- */

static void set_busy(gboolean busy)
{
    app.busy = busy;
    gtk_widget_set_sensitive(app.password, !busy);
    gtk_widget_set_sensitive(app.login, !busy);
    if (app.users) gtk_widget_set_sensitive(app.users, !busy);
    if (busy) gtk_spinner_start(GTK_SPINNER(app.spinner));
    else gtk_spinner_stop(GTK_SPINNER(app.spinner));
    gtk_widget_set_visible(app.spinner, busy);
}

static void show_message(const char *text)
{
    gtk_label_set_text(GTK_LABEL(app.message), text ? text : "");
    gtk_widget_set_visible(app.message, text && *text);
}

static void logged_in(GObject *src, GAsyncResult *res, gpointer data)
{
    (void)src; (void)data;
    Attempt *a = g_task_get_task_data(G_TASK(res));
    gboolean ok = g_task_propagate_boolean(G_TASK(res), NULL);
    set_busy(FALSE);
    if (ok) {
        app.done = TRUE;
        show_message(a->text);
        gtk_widget_destroy(app.window);  /* greetd starts the session when we end */
        return;
    }
    show_message(a->text);
    gtk_entry_set_text(GTK_ENTRY(app.password), "");
    gtk_widget_grab_focus(app.password);
}

static void on_login(void)
{
    if (app.busy) return;
    const char *user = chosen_user();
    if (!user) return;
    Attempt *a = g_new0(Attempt, 1);
    a->user = g_strdup(user);
    a->password = g_strdup(gtk_entry_get_text(GTK_ENTRY(app.password)));
    const char *s = g_getenv("DISTRO_SESSION");
    a->session = g_strdup(s && *s ? s : "/usr/local/bin/distro-session");
    gtk_entry_set_text(GTK_ENTRY(app.password), "");
    show_message(NULL);
    set_busy(TRUE);
    GTask *task = g_task_new(NULL, NULL, logged_in, NULL);
    g_task_set_task_data(task, a, (GDestroyNotify)attempt_free);
    g_task_run_in_thread(task, log_in_thread);
    g_object_unref(task);
}

static void run_power(const char *var, const char *fallback)
{
    const char *cmd = g_getenv(var);
    GError *err = NULL;
    char *out = NULL, *errout = NULL;
    int status = 0;
    if (!g_spawn_command_line_sync(cmd && *cmd ? cmd : fallback, &out, &errout, &status, &err)) {
        show_message(err->message);
        g_error_free(err);
    } else if (!g_spawn_check_wait_status(status, NULL)) {
        char *t = g_strstrip(g_strdup(errout && *errout ? errout : T("Refused.", "Rifiutato.")));
        show_message(t);
        g_free(t);
    }
    g_free(out);
    g_free(errout);
}

static void on_poweroff(void) { run_power("POWEROFF", "systemctl poweroff"); }
static void on_reboot(void) { run_power("REBOOT", "systemctl reboot"); }

static GtkWidget *button(const char *label, const char *name, GCallback cb)
{
    GtkWidget *b = gtk_button_new_with_mnemonic(label);
    gtk_widget_set_name(b, name);
    g_signal_connect_swapped(b, "clicked", cb, NULL);
    return b;
}

static void on_destroy(void)
{
    if (gtk_main_level()) gtk_main_quit();
}

static void load_style(void)
{
    const char *bg = g_getenv("DISTRO_GREETER_BACKGROUND");
    if (!bg || !*bg) bg = "/usr/share/backgrounds/distro/wallpaper.jpg";
    char *css = g_strdup_printf(
        "window.greeter { background-color: #1d1d1d; %s%s%s }"
        ".card { background-color: rgba(24,24,24,0.86); border-radius: 14px; padding: 28px 32px; }"
        ".card .host { font-size: 20px; font-weight: bold; }"
        ".card .user { font-size: 15px; }"
        ".card .message { color: #ff8a80; }"
        ".power { background-color: rgba(24,24,24,0.80); border-radius: 10px; padding: 6px; }",
        g_file_test(bg, G_FILE_TEST_EXISTS) ? "background-image: url(\"file://" : "",
        g_file_test(bg, G_FILE_TEST_EXISTS) ? bg : "",
        g_file_test(bg, G_FILE_TEST_EXISTS) ? "\"); background-size: cover; background-position: center;" : "");
    GtkCssProvider *p = gtk_css_provider_new();
    gtk_css_provider_load_from_data(p, css, -1, NULL);
    gtk_style_context_add_provider_for_screen(gdk_screen_get_default(), GTK_STYLE_PROVIDER(p),
                                              GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_unref(p);
    g_free(css);
}

static void build_window(void)
{
    load_style();
    app.window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
    gtk_widget_set_name(app.window, "greeter");
    gtk_style_context_add_class(gtk_widget_get_style_context(app.window), "greeter");
    gtk_window_set_title(GTK_WINDOW(app.window), "Login");
    gtk_window_set_default_size(GTK_WINDOW(app.window), 1024, 700);
    g_signal_connect(app.window, "destroy", G_CALLBACK(on_destroy), NULL);

    GtkWidget *overlay = gtk_overlay_new();
    gtk_container_add(GTK_CONTAINER(app.window), overlay);
    GtkWidget *fill = gtk_event_box_new();
    gtk_widget_set_hexpand(fill, TRUE);
    gtk_widget_set_vexpand(fill, TRUE);
    gtk_widget_set_app_paintable(fill, TRUE);
    gtk_container_add(GTK_CONTAINER(overlay), fill);

    GtkWidget *card = gtk_box_new(GTK_ORIENTATION_VERTICAL, 12);
    gtk_style_context_add_class(gtk_widget_get_style_context(card), "card");
    gtk_widget_set_halign(card, GTK_ALIGN_CENTER);
    gtk_widget_set_valign(card, GTK_ALIGN_CENTER);
    gtk_widget_set_size_request(card, 340, -1);
    gtk_overlay_add_overlay(GTK_OVERLAY(overlay), card);

    /* The logo from its file: the greeter's user has no icon theme set up,
     * and a name it cannot find would show a broken picture. */
    const char *lp = g_getenv("DISTRO_GREETER_LOGO");
    if (!lp || !*lp) lp = "/usr/share/icons/hicolor/128x128/apps/distro-logo.png";
    GdkPixbuf *pb = gdk_pixbuf_new_from_file_at_size(lp, 96, 96, NULL);
    if (pb) {
        GtkWidget *logo = gtk_image_new_from_pixbuf(pb);
        gtk_widget_set_name(logo, "logo");
        gtk_box_pack_start(GTK_BOX(card), logo, FALSE, FALSE, 0);
        g_object_unref(pb);
    }
    char host[256] = "";
    gethostname(host, sizeof host - 1);
    GtkWidget *hl = gtk_label_new(host);
    gtk_widget_set_name(hl, "host");
    gtk_style_context_add_class(gtk_widget_get_style_context(hl), "host");
    gtk_box_pack_start(GTK_BOX(card), hl, FALSE, FALSE, 0);

    GPtrArray *labels = g_ptr_array_new_with_free_func(g_free);
    app.names = g_ptr_array_new_with_free_func(g_free);
    load_users(app.names, labels);
    if (app.names->len > 1) {
        app.users = gtk_combo_box_text_new();
        gtk_widget_set_name(app.users, "users");
        for (guint i = 0; i < labels->len; i++)
            gtk_combo_box_text_append_text(GTK_COMBO_BOX_TEXT(app.users), g_ptr_array_index(labels, i));
        gtk_combo_box_set_active(GTK_COMBO_BOX(app.users), 0);
        gtk_box_pack_start(GTK_BOX(card), app.users, FALSE, FALSE, 0);
    } else {
        app.user_label = gtk_label_new(labels->len ? g_ptr_array_index(labels, 0)
                                                   : T("No user to log in.", "Nessun utente per accedere."));
        gtk_widget_set_name(app.user_label, "user");
        gtk_style_context_add_class(gtk_widget_get_style_context(app.user_label), "user");
        gtk_box_pack_start(GTK_BOX(card), app.user_label, FALSE, FALSE, 0);
    }
    g_ptr_array_free(labels, TRUE);

    app.password = gtk_entry_new();
    gtk_widget_set_name(app.password, "password");
    gtk_entry_set_visibility(GTK_ENTRY(app.password), FALSE);
    gtk_entry_set_input_purpose(GTK_ENTRY(app.password), GTK_INPUT_PURPOSE_PASSWORD);
    gtk_entry_set_placeholder_text(GTK_ENTRY(app.password), T("Password", "Password"));
    g_signal_connect_swapped(app.password, "activate", G_CALLBACK(on_login), NULL);
    gtk_box_pack_start(GTK_BOX(card), app.password, FALSE, FALSE, 0);

    GtkWidget *row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    app.spinner = gtk_spinner_new();
    gtk_box_pack_start(GTK_BOX(row), app.spinner, FALSE, FALSE, 0);
    app.login = button(T("_Log in", "_Accedi"), "login", G_CALLBACK(on_login));
    gtk_style_context_add_class(gtk_widget_get_style_context(app.login), "suggested-action");
    gtk_box_pack_end(GTK_BOX(row), app.login, FALSE, FALSE, 0);
    gtk_box_pack_start(GTK_BOX(card), row, FALSE, FALSE, 0);

    app.message = gtk_label_new("");
    gtk_widget_set_name(app.message, "message");
    gtk_style_context_add_class(gtk_widget_get_style_context(app.message), "message");
    gtk_label_set_line_wrap(GTK_LABEL(app.message), TRUE);
    gtk_label_set_max_width_chars(GTK_LABEL(app.message), 40);
    gtk_box_pack_start(GTK_BOX(card), app.message, FALSE, FALSE, 0);
    gtk_widget_set_sensitive(app.login, app.names->len > 0);
    gtk_widget_set_sensitive(app.password, app.names->len > 0);

    GtkWidget *power = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 6);
    gtk_style_context_add_class(gtk_widget_get_style_context(power), "power");
    gtk_widget_set_halign(power, GTK_ALIGN_END);
    gtk_widget_set_valign(power, GTK_ALIGN_END);
    gtk_widget_set_margin_end(power, 18);
    gtk_widget_set_margin_bottom(power, 18);
    gtk_box_pack_start(GTK_BOX(power), button(T("_Restart", "_Riavvia"), "reboot", G_CALLBACK(on_reboot)), FALSE, FALSE, 0);
    gtk_box_pack_start(GTK_BOX(power), button(T("_Switch off", "_Spegni"), "poweroff", G_CALLBACK(on_poweroff)), FALSE, FALSE, 0);
    gtk_overlay_add_overlay(GTK_OVERLAY(overlay), power);

    gtk_widget_show_all(app.window);
    gtk_widget_hide(app.spinner);
    gtk_widget_hide(app.message);
    gtk_widget_grab_focus(app.password);
}

#ifndef DISTRO_GREETER_NO_MAIN
int main(int argc, char **argv)
{
    g_setenv("GTK_THEME", "Adwaita:dark", FALSE);
    gtk_init(&argc, &argv);
    build_window();
    gtk_window_fullscreen(GTK_WINDOW(app.window));
    gtk_main();
    return 0;
}
#endif
