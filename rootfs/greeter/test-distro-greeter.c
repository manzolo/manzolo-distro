/* The greeter against a fake greetd, on a virtual screen.
 *   test-distro-greeter MODE     MODE: two | one | none | info | second | nosock | look
 * The fake greetd answers "success" to the password "right", "auth_error"
 * to any other; it writes every message it gets in a list the test reads.
 * "look" is for the style sheet, the theme and the pictures the build made
 * (DISTRO_GREETER_STYLE, GTK_THEME, DISTRO_GREETER_ICONS from outside).
 */
#define DISTRO_GREETER_NO_MAIN
#include "distro-greeter.c"
#include <glib/gstdio.h>

static int failures;
#define CHECK(cond, what) do { if (cond) g_print("ok    %s\n", what); \
    else { g_print("FAIL  %s\n", what); failures++; } } while (0)

static const char *mode;
static GPtrArray *got;          /* the messages greetd received, as JSON */
static GMutex got_lock;
static char *dir;

static GtkWidget *named(GtkWidget *w, const char *name)
{
    if (!g_strcmp0(gtk_widget_get_name(w), name)) return w;
    if (GTK_IS_CONTAINER(w)) {
        GList *kids = gtk_container_get_children(GTK_CONTAINER(w));
        for (GList *l = kids; l; l = l->next) {
            GtkWidget *r = named(l->data, name);
            if (r) { g_list_free(kids); return r; }
        }
        g_list_free(kids);
    }
    return NULL;
}

static void spin(int ms)
{
    gint64 end = g_get_monotonic_time() + ms * 1000;
    while (g_get_monotonic_time() < end) {
        while (gtk_events_pending()) gtk_main_iteration();
        g_usleep(5000);
    }
}

static void wait_idle(void)
{
    for (int i = 0; i < 400 && app.busy; i++) spin(10);
    spin(50);
}

/* ---- the fake greetd ---------------------------------------------------- */

static gboolean fake_send(GSocketConnection *c, const char *json)
{
    uint32_t n = strlen(json);
    GOutputStream *o = g_io_stream_get_output_stream(G_IO_STREAM(c));
    return g_output_stream_write_all(o, &n, 4, NULL, NULL, NULL)
        && g_output_stream_write_all(o, json, n, NULL, NULL, NULL);
}

static char *fake_recv(GSocketConnection *c)
{
    GInputStream *in = g_io_stream_get_input_stream(G_IO_STREAM(c));
    uint32_t n;
    gsize r;
    if (!g_input_stream_read_all(in, &n, 4, &r, NULL, NULL) || r != 4) return NULL;
    char *b = g_malloc0(n + 1);
    if (!g_input_stream_read_all(in, b, n, &r, NULL, NULL) || r != n) { g_free(b); return NULL; }
    g_mutex_lock(&got_lock);
    g_ptr_array_add(got, g_strdup(b));
    g_mutex_unlock(&got_lock);
    return b;
}

static void fake_conversation(GSocketConnection *c)
{
    char *m;
    int secrets = 0;
    while ((m = fake_recv(c))) {
        if (strstr(m, "\"create_session\"")) {
            if (!g_strcmp0(mode, "info"))
                fake_send(c, "{\"type\":\"auth_message\",\"auth_message_type\":\"info\",\"auth_message\":\"Welcome back\"}");
            else
                fake_send(c, "{\"type\":\"auth_message\",\"auth_message_type\":\"secret\",\"auth_message\":\"Password: \"}");
        } else if (strstr(m, "\"post_auth_message_response\"")) {
            if (!strstr(m, "\"response\"")) {
                /* the answer to the info: now the password */
                fake_send(c, "{\"type\":\"auth_message\",\"auth_message_type\":\"secret\",\"auth_message\":\"Password: \"}");
            } else if (!g_strcmp0(mode, "second") && ++secrets == 1) {
                fake_send(c, "{\"type\":\"auth_message\",\"auth_message_type\":\"secret\",\"auth_message\":\"New password: \"}");
            } else if (strstr(m, "\"right\"")) {
                fake_send(c, "{\"type\":\"success\"}");
            } else {
                fake_send(c, "{\"type\":\"error\",\"error_type\":\"auth_error\",\"description\":\"pam_authenticate: AUTH_ERR\"}");
            }
        } else if (strstr(m, "\"start_session\"") || strstr(m, "\"cancel_session\"")) {
            fake_send(c, "{\"type\":\"success\"}");
        }
        g_free(m);
    }
}

static gpointer fake_greetd(gpointer listener)
{
    for (;;) {
        GSocketConnection *c = g_socket_listener_accept(listener, NULL, NULL, NULL);
        if (!c) return NULL;
        fake_conversation(c);
        g_object_unref(c);
    }
}

static gboolean any(const char *a, const char *b)
{
    gboolean r = FALSE;
    g_mutex_lock(&got_lock);
    for (guint i = 0; i < got->len; i++) {
        const char *m = g_ptr_array_index(got, i);
        if (strstr(m, a) && (!b || strstr(m, b))) r = TRUE;
    }
    g_mutex_unlock(&got_lock);
    return r;
}

static void clear_got(void)
{
    g_mutex_lock(&got_lock);
    g_ptr_array_set_size(got, 0);
    g_mutex_unlock(&got_lock);
}

static const char *message_text(void)
{
    return gtk_widget_get_visible(app.message) ? gtk_label_get_text(GTK_LABEL(app.message)) : "";
}

static void try_password(const char *pw)
{
    gtk_entry_set_text(GTK_ENTRY(app.password), pw);
    gtk_button_clicked(GTK_BUTTON(app.login));
    CHECK(!strcmp(gtk_entry_get_text(GTK_ENTRY(app.password)), ""), "the entry is emptied at once");
    wait_idle();
}

static char *file_text(const char *path)
{
    char *t = NULL;
    g_file_get_contents(path, &t, NULL, NULL);
    return t ? t : g_strdup("");
}

/* The same colour, whatever its transparency. */
static gboolean same_colour(const GdkRGBA *a, const GdkRGBA *b)
{
    return ABS(a->red - b->red) < 0.002 && ABS(a->green - b->green) < 0.002 && ABS(a->blue - b->blue) < 0.002;
}

/* Is the widget called `name` on this colour? */
static gboolean behind_is(const char *name, const GdkRGBA *wanted)
{
    GtkWidget *w = named(app.window, name);
    if (!w) return FALSE;
    GdkRGBA *c = NULL;
    GtkStyleContext *sc = gtk_widget_get_style_context(w);
    gtk_style_context_get(sc, gtk_style_context_get_state(sc), "background-color", &c, NULL);
    gboolean same = same_colour(c, wanted);
    if (!same) {
        char *is = gdk_rgba_to_string(c), *not = gdk_rgba_to_string(wanted);
        g_print("      %s is on %s, not on %s\n", name, is, not);
        g_free(is);
        g_free(not);
    }
    gdk_rgba_free(c);
    return same;
}

/* A colour the theme gives a name to. */
static GdkRGBA of_the_theme(const char *name)
{
    GdkRGBA c = { 0, 0, 0, 0 };
    gtk_style_context_lookup_color(gtk_widget_get_style_context(app.window), name, &c);
    return c;
}

/* The colour written in an environment variable ("#rrggbb"). */
static GdkRGBA of_the_look(const char *var)
{
    GdkRGBA c = { -1, -1, -1, 0 };
    gdk_rgba_parse(&c, setting(var, ""));
    return c;
}

int main(int argc, char **argv)
{
    mode = argc > 1 ? argv[1] : "two";
    dir = g_dir_make_tmp("greeter-test-XXXXXX", NULL);
    g_setenv("LANG", "C", TRUE);

    /* /etc/passwd as the greeter reads it */
    char *pw = g_build_filename(dir, "passwd", NULL);
    const char *people =
        !g_strcmp0(mode, "none") ? "root:x:0:0:root:/root:/bin/bash\n" :
        !g_strcmp0(mode, "one")  ? "root:x:0:0:root:/root:/bin/bash\n"
                                   "carla:x:1000:1000:,,,:/home/carla:/bin/bash\n" :
        "root:x:0:0:root:/root:/bin/bash\n"
        "daemon:x:1:1:daemon:/usr/sbin:/usr/sbin/nologin\n"
        "alice:x:1001:1001:Alice Rossi,,,:/home/alice:/bin/zsh\n"
        "svc:x:1002:1002::/srv:/usr/sbin/nologin\n"
        "nope:x:1003:1003::/home/nope:/bin/false\n"
        "nobody:x:65534:65534:nobody:/nonexistent:/bin/sh\n"
        "bob:x:1000:1000::/home/bob:/bin/bash\n";
    g_file_set_contents(pw, people, -1, NULL);
    passwd_file = pw;

    /* the fake greetd */
    char *sock = g_build_filename(dir, "greetd.sock", NULL);
    got = g_ptr_array_new_with_free_func(g_free);
    GSocketListener *l = g_socket_listener_new();
    GSocketAddress *addr = g_unix_socket_address_new(sock);
    g_socket_listener_add_address(l, addr, G_SOCKET_TYPE_STREAM, G_SOCKET_PROTOCOL_DEFAULT, NULL, NULL, NULL);
    g_thread_new("greetd", fake_greetd, l);
    if (g_strcmp0(mode, "nosock")) g_setenv("GREETD_SOCK", sock, TRUE);
    else g_unsetenv("GREETD_SOCK");
    g_setenv("DISTRO_SESSION", "/test/session", TRUE);
    char *off = g_build_filename(dir, "off", NULL);
    char *cmd = g_strdup_printf("sh -c 'echo off >> %s'", off);
    g_setenv("POWEROFF", cmd, TRUE);
    g_setenv("REBOOT", "sh -c 'echo reboot is not allowed here >&2; exit 1'", TRUE);

    /* a logo that exists in "one", none in the others: no broken picture */
    char *logo = g_build_filename(dir, "logo.png", NULL);
    if (!g_strcmp0(mode, "one")) {
        GdkPixbuf *px = gdk_pixbuf_new(GDK_COLORSPACE_RGB, TRUE, 8, 128, 128);
        gdk_pixbuf_fill(px, 0xff8800ff);
        gdk_pixbuf_save(px, logo, "png", NULL, NULL);
        g_object_unref(px);
    }
    g_setenv("DISTRO_GREETER_LOGO", logo, TRUE);

    /* a style sheet with a colour of its own in "one", one with a mistake
     * in "info", none in the others; and the picture of one button only */
    if (g_strcmp0(mode, "look")) {
        char *sheet = g_build_filename(dir, "greeter.css", NULL);
        if (!g_strcmp0(mode, "one"))
            g_file_set_contents(sheet, ".card { background-color: rgb(1,2,3); }", -1, NULL);
        if (!g_strcmp0(mode, "info"))
            g_file_set_contents(sheet, ".card { background-color: rgb(1,2,3); } .power { color: no-such-colour; }", -1, NULL);
        g_setenv("DISTRO_GREETER_STYLE", sheet, TRUE);
        char *icon = g_build_filename(dir, "restart.svg", NULL);
        GdkPixbuf *px = gdk_pixbuf_new(GDK_COLORSPACE_RGB, TRUE, 8, 24, 24);
        gdk_pixbuf_fill(px, 0xffffffff);
        gdk_pixbuf_save(px, icon, "png", NULL, NULL);
        g_object_unref(px);
        g_setenv("DISTRO_GREETER_ICONS", dir, TRUE);
    }
    gtk_init(&argc, &argv);
    build_window();
    spin(200);
    const GdkRGBA ours = { 1 / 255., 2 / 255., 3 / 255., 1 };

    if (!g_strcmp0(mode, "two")) {
        CHECK(app.users && !app.user_label, "two people: a list");
        CHECK(!named(app.window, "logo"), "no logo file: no picture at all");
        CHECK(app.names->len == 2, "only the people: no root, nologin, /bin/false or nobody");
        CHECK(app.names->len == 2 && !strcmp(g_ptr_array_index(app.names, 0), "bob")
              && !strcmp(g_ptr_array_index(app.names, 1), "alice"), "in the order of their uid");
        CHECK(!g_strcmp0(chosen_user(), "bob"), "the first one is chosen");
        char *label = app.users ? gtk_combo_box_text_get_active_text(GTK_COMBO_BOX_TEXT(app.users)) : NULL;
        CHECK(label && !strcmp(label, "bob"), "a name without a full name");
        g_free(label);
        CHECK(gtk_widget_is_focus(app.password), "the password has the focus");
        GdkRGBA plain = of_the_theme("theme_bg_color");
        CHECK(behind_is("card", &plain), "no style sheet: the card in the colours of the theme");

        /* a wrong password */
        try_password("nope");
        CHECK(strstr(message_text(), "Wrong password") != NULL, "a wrong password is said");
        CHECK(any("create_session", "\"bob\""), "greetd is asked for bob");
        CHECK(any("post_auth_message_response", "\"nope\""), "the password typed is sent");
        CHECK(any("cancel_session", NULL), "the attempt is cancelled");
        CHECK(!any("start_session", NULL), "no session is started");
        CHECK(!app.done && gtk_widget_get_sensitive(app.password), "the window is ready again");

        /* the right one, for alice */
        clear_got();
        gtk_combo_box_set_active(GTK_COMBO_BOX(app.users), 1);
        try_password("right");
        CHECK(any("create_session", "\"alice\""), "greetd is asked for the one chosen");
        CHECK(any("start_session", "\"/test/session\""), "the session is started");
        CHECK(any("start_session", "XDG_SESSION_TYPE=wayland"), "as a Wayland session");
        CHECK(!any("cancel_session", NULL), "nothing cancelled");
        CHECK(app.done, "the greeter ends");
    } else if (!g_strcmp0(mode, "one")) {
        CHECK(!app.users && app.user_label, "one person: no list");
        CHECK(app.user_label && !strcmp(gtk_label_get_text(GTK_LABEL(app.user_label)), "carla"), "the name shown");
        CHECK(!g_strcmp0(chosen_user(), "carla"), "and chosen");
        GtkWidget *lg = named(app.window, "logo");
        CHECK(lg && gtk_image_get_pixbuf(GTK_IMAGE(lg))
              && gdk_pixbuf_get_width(gtk_image_get_pixbuf(GTK_IMAGE(lg))) == 96, "the logo, at 96 pixels");
        CHECK(behind_is("card", &ours), "the style sheet is read");
        GtkWidget *sys = named(app.window, "system");
        char *os = g_get_os_info(G_OS_INFO_KEY_NAME);
        CHECK(sys && !strcmp(gtk_label_get_text(GTK_LABEL(sys)), os), "the name of the system over the user");
        char *after = version_after("Manzolo OS", "Manzolo OS 0.12.0 (Ubuntu)");
        CHECK(!g_strcmp0(after, "0.12.0 (Ubuntu)"), "the version is what follows the name");
        g_free(after);
        CHECK(!version_after("Manzolo OS", "Manzolo OSX 1") && !version_after("Manzolo OS", "Manzolo OS")
              && !version_after("Manzolo OS", NULL), "another name, or no version: nothing");
        char *pretty = g_get_os_info(G_OS_INFO_KEY_PRETTY_NAME);
        after = version_after(os, pretty);
        GtkWidget *ver = named(app.window, "version");
        CHECK(after && ver && !strcmp(gtk_label_get_text(GTK_LABEL(ver)), after), "and it is under the name");
        g_free(after);
        g_free(pretty);
        g_free(os);
        CHECK(gtk_button_get_image(GTK_BUTTON(named(app.window, "reboot"))) != NULL, "Restart with its picture");
        CHECK(!gtk_button_get_image(GTK_BUTTON(named(app.window, "poweroff"))),
              "Switch off without the file: the word alone, no broken picture");
        /* power off and restart */
        gtk_button_clicked(GTK_BUTTON(named(app.window, "poweroff")));
        char *t = file_text(off);
        CHECK(!strcmp(t, "off\n"), "Switch off runs its command");
        g_free(t);
        gtk_button_clicked(GTK_BUTTON(named(app.window, "reboot")));
        CHECK(strstr(message_text(), "reboot is not allowed here") != NULL, "a refused restart is said");
        try_password("right");
        CHECK(any("create_session", "\"carla\""), "greetd is asked for carla");
        CHECK(app.done, "the greeter ends");
    } else if (!g_strcmp0(mode, "none")) {
        CHECK(app.user_label && strstr(gtk_label_get_text(GTK_LABEL(app.user_label)), "No user"), "no person: said");
        CHECK(!gtk_widget_get_sensitive(app.login), "and no login");
    } else if (!g_strcmp0(mode, "info")) {
        try_password("nope");
        CHECK(strstr(message_text(), "Welcome back") && strstr(message_text(), "Wrong password"),
              "what PAM says is shown with the failure");
        CHECK(any("post_auth_message_response", NULL) && any("cancel_session", NULL), "answered, then cancelled");
        GdkRGBA plain = of_the_theme("theme_bg_color");
        CHECK(behind_is("card", &plain), "a style sheet with a mistake is left out whole");
    } else if (!g_strcmp0(mode, "second")) {
        try_password("right");
        CHECK(strstr(message_text(), "New password") && strstr(message_text(), "text console"),
              "a second question sends to the console");
        CHECK(any("cancel_session", NULL) && !any("start_session", NULL), "cancelled, no session");
        CHECK(!app.done, "the greeter stays");
    } else if (!g_strcmp0(mode, "nosock")) {
        try_password("right");
        CHECK(strstr(message_text(), "GREETD_SOCK") != NULL, "without greetd: said");
        CHECK(!app.done, "the greeter stays");
    } else if (!g_strcmp0(mode, "look")) {
        /* G_DEBUG=fatal-warnings, from outside: a mistake in the theme or in
         * the sheet has already ended the program here. LOOK_BG and
         * LOOK_ACCENT, from look.conf, are the colours to be found. */
        GdkRGBA bg = of_the_look("LOOK_BG"), accent = of_the_look("LOOK_ACCENT");
        GdkRGBA selected = of_the_theme("theme_selected_bg_color");
        CHECK(behind_is("card", &bg), "the card is on the colour of the bar");
        CHECK(same_colour(&selected, &accent), "the theme has our accent");
        CHECK(gtk_button_get_image(GTK_BUTTON(named(app.window, "reboot"))) != NULL
              && gtk_button_get_image(GTK_BUTTON(named(app.window, "poweroff"))) != NULL,
              "both power buttons with their picture");
    }

    g_print("%s: %d failed\n", mode, failures);
    return failures ? 1 : 0;
}
