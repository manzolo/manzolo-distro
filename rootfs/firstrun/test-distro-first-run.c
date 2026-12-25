/* The window of the first start on a virtual screen, with a made-up list of
 * keyboards and of time zones, and a fake distro-first-run-apply that writes
 * down what it is given.
 *   test-distro-first-run MODE
 *   MODE: fields | checks | apply | refused | keyboard | state | mark | look
 */
#define DISTRO_FIRST_RUN_NO_MAIN
#include "distro-first-run.c"
#include <glib/gstdio.h>

static int failures;
#define CHECK(cond, what) do { if (cond) g_print("ok    %s\n", what); \
    else { g_print("FAIL  %s\n", what); failures++; } } while (0)

static char *dir, *given, *state, *mark;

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
    spin(30);
    for (int i = 0; i < 400 && app.busy; i++) spin(10);
    spin(50);
}

static void put(const char *name, const char *text)
{
    char *path = g_build_filename(dir, name, NULL);
    char *folder = g_path_get_dirname(path);
    g_mkdir_with_parents(folder, 0755);
    g_file_set_contents(path, text, -1, NULL);
    g_free(folder);
    g_free(path);
}

static char *slurp(const char *path)
{
    char *text = NULL;
    g_file_get_contents(path, &text, NULL, NULL);
    return text ? text : g_strdup("");
}

static void fill(const char *zone, const char *host, const char *password, const char *again)
{
    gtk_entry_set_text(GTK_ENTRY(app.zone), zone);
    gtk_entry_set_text(GTK_ENTRY(app.host), host);
    gtk_entry_set_text(GTK_ENTRY(app.password), password);
    gtk_entry_set_text(GTK_ENTRY(app.again), again);
}

static const char *message(void)
{
    return gtk_label_get_text(GTK_LABEL(app.message));
}

/* The apply that is run: writes its input in "given", then does as told. */
static void fake_apply(const char *ending)
{
    char *script = g_strdup_printf("#!/bin/sh\ncat > '%s'\n%s\n", given, ending);
    put("apply", script);
    g_free(script);
    char *path = g_build_filename(dir, "apply", NULL);
    g_chmod(path, 0755);
    g_setenv("DISTRO_FIRST_RUN_APPLY", path, TRUE);
    g_free(path);
}

int main(int argc, char **argv)
{
    const char *mode = argc > 1 ? argv[1] : "fields";
    gtk_init(&argc, &argv);
    g_setenv("LANG", "C.UTF-8", TRUE);
    if (!g_strcmp0(mode, "look")) {
        /* what the build made: no warning of GTK is allowed (run-tests.sh) */
        app.result = 1;
        build_window("it");
        spin(200);
        CHECK(app.window != NULL, "the window opens wearing the look of the build");
        return failures != 0;
    }
    dir = g_dir_make_tmp("first-run-XXXXXX", NULL);
    given = g_build_filename(dir, "given", NULL);
    state = g_build_filename(dir, "state", NULL);
    mark = g_build_filename(dir, "mark", NULL);
    put("base.lst", "! model\n  pc105           Generic 105-key PC\n\n! layout\n  us              English (US)\n"
                    "  it              Italian\n  de              German\n\n! variant\n  nodeadkeys      de: German (no dead keys)\n");
    put("zoneinfo/zone1970.tab", "# comment\nIT,SM,VA\t+4154+01229\tEurope/Rome\tItaly\nUS\t+404251-0740023\tAmerica/New_York\tEastern\n");
    put("zoneinfo/Europe/Rome", "TZif");
    put("zoneinfo/America/New_York", "TZif");
    put("zoneinfo/UTC", "TZif");
    put("mark", "");
    char *list = g_build_filename(dir, "base.lst", NULL), *zones = g_build_filename(dir, "zoneinfo", NULL);
    char *local = g_build_filename(dir, "localtime", NULL), *rome = g_build_filename(zones, "Europe/Rome", NULL);
    g_assert(symlink(rome, local) == 0);
    g_setenv("DISTRO_XKB_LIST", list, TRUE);
    g_setenv("DISTRO_ZONEINFO", zones, TRUE);
    g_setenv("DISTRO_LOCALTIME", local, TRUE);
    g_setenv("DISTRO_FIRST_RUN_STATE", state, TRUE);
    g_setenv("DISTRO_FIRST_RUN_MARK", mark, TRUE);
    g_setenv("DISTRO_GREETER_STYLE", "/nonexistent.css", TRUE);
    g_setenv("DISTRO_GREETER_BACKGROUND", "/nonexistent.jpg", TRUE);
    fake_apply("exit 0");
    if (!g_strcmp0(mode, "state"))
        put("state", "keyboard=de\ntimezone=America/New_York\nhostname=kept-name\nask=no\n");
    app.result = 1;
    build_window(!g_strcmp0(mode, "state") ? "de" : "it");
    spin(100);
    char *again_flag = g_strconcat(state, ".again", NULL);

    if (!g_strcmp0(mode, "fields")) {
        CHECK(app.layouts->len == 3, "three keyboards in the list, and no variant or model");
        CHECK(!strcmp(chosen_layout(), "it"), "the keyboard the window was started with is the chosen one");
        char *shown = gtk_combo_box_text_get_active_text(GTK_COMBO_BOX_TEXT(app.keyboard));
        CHECK(!g_strcmp0(shown, "Italian (it)"), "shown by its name and its id");
        g_free(shown);
        CHECK(!strcmp(gtk_entry_get_text(GTK_ENTRY(app.zone)), "Europe/Rome"), "the time zone of the system is proposed");
        CHECK(!strcmp(gtk_entry_get_text(GTK_ENTRY(app.host)), g_get_host_name()), "and its name");
        CHECK(asks(), "asking for the password at the start is the proposal");
        CHECK(!gtk_entry_get_visibility(GTK_ENTRY(app.password)) && !gtk_entry_get_visibility(GTK_ENTRY(app.again)),
              "the passwords are not shown");
        CHECK(gtk_entry_get_visibility(GTK_ENTRY(app.try)), "what is typed to try the keys is");
        CHECK(app.zones->len == 3, "two zones of the table, and UTC");
    } else if (!g_strcmp0(mode, "checks")) {
        struct { const char *zone, *host, *pw, *again, *says, *what; } wrong[] = {
            { "Europe/Rome", "pc", "", "", "empty", "an empty password is refused" },
            { "Europe/Rome", "pc", "one", "two", "differ", "two different passwords are refused" },
            { "Europe/Paris", "pc", "one", "one", "time zone", "a time zone that is not there is refused" },
            { "../../etc/passwd", "pc", "one", "one", "time zone", "and a path in its place" },
            { "Europe/Rome", "-pc", "one", "one", "name of the PC", "a name that starts with a hyphen is refused" },
            { "Europe/Rome", "my pc", "one", "one", "name of the PC", "and one with a space" },
            { "Europe/Rome", "", "one", "one", "name of the PC", "and an empty one" },
        };
        for (guint i = 0; i < G_N_ELEMENTS(wrong); i++) {
            fill(wrong[i].zone, wrong[i].host, wrong[i].pw, wrong[i].again);
            gtk_button_clicked(GTK_BUTTON(app.start));
            wait_idle();
            CHECK(app.window && strstr(message(), wrong[i].says) && !g_file_test(given, G_FILE_TEST_EXISTS), wrong[i].what);
        }
    } else if (!g_strcmp0(mode, "apply")) {
        fill("America/New_York", "new-name", "pass word=è$'\"", "pass word=è$'\"");
        gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(app.ask), FALSE);
        gtk_button_clicked(GTK_BUTTON(app.start));
        CHECK(app.window && !*gtk_entry_get_text(GTK_ENTRY(app.password)) && !*gtk_entry_get_text(GTK_ENTRY(app.again)),
              "the passwords leave the window as soon as they are sent");
        wait_idle();
        char *got = slurp(given);
        CHECK(!strcmp(got, "keyboard=it\ntimezone=America/New_York\nhostname=new-name\nautologin=yes\n"
                           "password=pass word=è$'\"\n"), "the answers reach the apply on its input, as they were given");
        g_free(got);
        CHECK(app.window == NULL && app.result == 0, "and the window ends well");
        CHECK(!g_file_test(state, G_FILE_TEST_EXISTS), "nothing is left in the file of the answers");
    } else if (!g_strcmp0(mode, "refused")) {
        fake_apply("echo 'the password was refused' >&2\nexit 1");
        fill("Europe/Rome", "pc", "secret", "secret");
        gtk_button_clicked(GTK_BUTTON(app.start));
        wait_idle();
        CHECK(app.window != NULL && app.result != 0, "an apply that fails leaves the window there");
        CHECK(strstr(message(), "Nothing was changed") && strstr(message(), "the password was refused"),
              "with what it said");
        CHECK(gtk_widget_get_sensitive(app.start), "and the button works again");
        g_setenv("DISTRO_FIRST_RUN_APPLY", "/nonexistent/apply", TRUE);
        fill("Europe/Rome", "pc", "secret", "secret");
        gtk_button_clicked(GTK_BUTTON(app.start));
        wait_idle();
        CHECK(app.window != NULL && *message() && !app.busy, "an apply that is not there is said, too");
    } else if (!g_strcmp0(mode, "keyboard")) {
        fill("America/New_York", "half-way", "typed-already", "");
        gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(app.ask), FALSE);
        int de = -1;
        for (guint i = 0; i < app.layouts->len; i++)
            if (!strcmp(g_ptr_array_index(app.layouts, i), "de")) de = (int)i;
        gtk_combo_box_set_active(GTK_COMBO_BOX(app.keyboard), de);
        spin(50);
        CHECK(app.window == NULL && app.result == 10, "another keyboard ends the window, to come back with it");
        char *got = slurp(state);
        CHECK(!strcmp(got, "keyboard=de\ntimezone=America/New_York\nhostname=half-way\nask=no\n"),
              "the answers so far are kept");
        CHECK(!strstr(got, "typed-already"), "not the password");
        g_free(got);
        CHECK(g_file_test(again_flag, G_FILE_TEST_EXISTS), "and \"again\" is left next to them");
        CHECK(!g_file_test(given, G_FILE_TEST_EXISTS), "nothing was applied");
    } else if (!g_strcmp0(mode, "state")) {
        CHECK(!strcmp(chosen_layout(), "de"), "the window that comes back has the new keyboard");
        CHECK(!strcmp(gtk_entry_get_text(GTK_ENTRY(app.zone)), "America/New_York")
              && !strcmp(gtk_entry_get_text(GTK_ENTRY(app.host)), "kept-name") && !asks(), "and the answers given before");
        CHECK(app.window != NULL && !g_file_test(again_flag, G_FILE_TEST_EXISTS), "coming back is not a change of keyboard");
    } else if (!g_strcmp0(mode, "mark")) {
        spin(1300);
        CHECK(app.window != NULL, "while the mark is there, the window stays");
        g_unlink(mark);
        spin(1500);
        CHECK(app.window == NULL && app.result == 0, "answered from elsewhere: the window ends by itself");
    } else {
        g_print("FAIL  no mode «%s»\n", mode);
        failures++;
    }
    g_print("%s: %d failed\n", mode, failures);
    return failures != 0;
}
