/* Drives distro-install-gtk against fake-distro-install: known answers in,
 * the arguments, the password file and what the window shows checked out.
 *
 *   test-distro-install-gtk ok | late | early | nolist
 *   test-distro-install-gtk steps SCRIPT
 *
 * In Italian or in English, after LANG. With TEXTS=FILE every text the window
 * showed is written there, one per line: run-tests.sh compares the two
 * languages. "steps" looks for each step the real distro-install prints
 * among the translated ones.
 */
#define DISTRO_INSTALL_GTK_NO_MAIN
#include "distro-install-gtk.c"

static int failures;
static const char *mode;

#define CHECK(cond, ...) do { if (!(cond)) { failures++; \
    g_printerr("FAIL %s:%d: ", __FILE__, __LINE__); g_printerr(__VA_ARGS__); g_printerr("\n"); } } while (0)

static void iterate(int ms)
{
    gint64 end = g_get_monotonic_time() + ms * 1000;
    while (g_get_monotonic_time() < end) {
        while (gtk_events_pending())
            gtk_main_iteration();
        g_usleep(5000);
    }
}

static GtkWidget *found;
static void find_in(GtkWidget *w, gpointer name)
{
    if (found)
        return;
    if (g_strcmp0(gtk_widget_get_name(w), name) == 0) {
        found = w;
        return;
    }
    if (GTK_IS_CONTAINER(w))
        gtk_container_forall(GTK_CONTAINER(w), find_in, name);
}
static GtkWidget *named(const char *name)
{
    found = NULL;
    GList *tops = gtk_window_list_toplevels();
    for (GList *l = tops; l && !found; l = l->next)
        find_in(l->data, (gpointer)name);
    g_list_free(tops);
    return found;
}

/* Every text on the screen now, added to the file of TEXTS. The log is not
 * among them: it is a text view, and it stays in English. */
static void note_text(FILE *f, const char *text)
{
    g_autofree char *line = g_strdelimit(g_strdup(text), "\n", ' ');
    if (*g_strstrip(line))
        fprintf(f, "%s\n", line);
}
static void note_texts_of(GtkWidget *w, gpointer f)
{
    if (!gtk_widget_get_mapped(w))
        return;
    if (GTK_IS_LABEL(w))
        note_text(f, gtk_label_get_text(GTK_LABEL(w)));
    if (GTK_IS_CONTAINER(w))
        gtk_container_forall(GTK_CONTAINER(w), note_texts_of, f);
}
static void note_texts(void)
{
    const char *path = g_getenv("TEXTS");
    FILE *f = path ? fopen(path, "a") : NULL;
    if (!f)
        return;
    note_text(f, gtk_window_get_title(GTK_WINDOW(app.window)));
    note_texts_of(app.window, f);
    fclose(f);
}

/* Install, then on the question page: Cancel or Erase and install. */
static void click_install(gboolean erase)
{
    gtk_button_clicked(GTK_BUTTON(named("install")));
    iterate(100);
    CHECK(g_strcmp0(gtk_stack_get_visible_child_name(GTK_STACK(app.stack)), "confirm") == 0,
          "no question before erasing");
    CHECK(strstr(gtk_label_get_text(GTK_LABEL(named("confirm-title"))), "/dev/vda"),
          "the question does not name the disk");
    iterate(300);
    note_texts();
    gtk_button_clicked(GTK_BUTTON(named(erase ? "erase" : "cancel")));
    iterate(150);
}

static char *fake_log(void)
{
    char *s = NULL;
    if (!g_file_get_contents(g_getenv("FAKE_LOG"), &s, NULL, NULL))
        s = g_strdup("");
    return s;
}

static const char *text_of(const char *name) { return gtk_label_get_text(GTK_LABEL(named(name))); }

static gboolean run(gpointer data)
{
    (void)data;
    iterate(200);
    if (g_strcmp0(mode, "nolist") == 0) {
        CHECK(gtk_widget_get_visible(named("no-disks")), "no message without a disk list");
        note_texts();
        CHECK(strstr(text_of("no-disks"), T("could not be read", "non si riescono a leggere")),
              "message: %s", text_of("no-disks"));
        CHECK(strstr(text_of("no-disks"), "password is required"), "the refusal is not shown: %s", text_of("no-disks"));
        CHECK(!gtk_widget_get_sensitive(named("install")), "install possible without disks");
        g_application_quit(g_application_get_default());
        return G_SOURCE_REMOVE;
    }
    GtkWidget *vda = named("disk-vda"), *sdb = named("disk-sdb");
    CHECK(vda && gtk_widget_get_sensitive(vda), "vda not offered");
    CHECK(sdb && !gtk_widget_get_sensitive(sdb), "a disk in use is offered");
    CHECK(vda && !gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(vda)), "a disk chosen by default");
    CHECK(!gtk_widget_get_visible(named("no-disks")), "no-disks shown with disks");
    CHECK(!gtk_widget_get_sensitive(named("install")), "install possible with no disk chosen");
    CHECK(strstr(text_of("hint"), T("disk", "disco")), "hint: %s", text_of("hint"));
    note_texts();

    gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(vda), TRUE);
    gtk_entry_set_text(GTK_ENTRY(named("hostname")), "bad_name");
    gtk_entry_set_text(GTK_ENTRY(named("password")), "se cret'1");
    gtk_entry_set_text(GTK_ENTRY(named("password-again")), "se cret'1");
    CHECK(!gtk_widget_get_sensitive(named("install")), "install possible with a bad name");
    note_texts();
    gtk_entry_set_text(GTK_ENTRY(named("hostname")), "testbox");
    gtk_entry_set_text(GTK_ENTRY(named("password-again")), "other");
    CHECK(!gtk_widget_get_sensitive(named("install")), "install possible with different passwords");
    CHECK(strstr(text_of("hint"), T("differ", "diverse")), "hint: %s", text_of("hint"));
    note_texts();
    gtk_entry_set_text(GTK_ENTRY(named("password-again")), "se cret'1");
    gtk_entry_set_text(GTK_ENTRY(named("password")), "");
    gtk_entry_set_text(GTK_ENTRY(named("password-again")), "");
    CHECK(!gtk_widget_get_sensitive(named("install")), "install possible with no password");
    note_texts();
    gtk_entry_set_text(GTK_ENTRY(named("password")), "se cret'1");
    gtk_entry_set_text(GTK_ENTRY(named("password-again")), "se cret'1");
    CHECK(gtk_widget_get_sensitive(named("install")), "install not possible with everything given");
    gboolean autologin = g_strcmp0(mode, "late") == 0;
    CHECK(!gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(named("autologin"))), "automatic login on by default");
    gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(named("autologin")), autologin);

    click_install(FALSE);
    g_autofree char *after_cancel = fake_log();
    CHECK(*after_cancel == '\0', "cancel still ran the installer: %s", after_cancel);
    CHECK(g_strcmp0(gtk_stack_get_visible_child_name(GTK_STACK(app.stack)), "form") == 0, "cancel left the form");

    click_install(TRUE);
    /* "early" ends at once, before the first look: the race between the
     * end of the output and the exit is what it is there for. */
    if (g_strcmp0(mode, "early") != 0) {
        CHECK(app.running, "not running after confirming");
        CHECK(on_delete(), "the window can be closed while writing the disk");
    }
    double best = 0;
    gboolean saw_copy = FALSE;
    for (int i = 0; i < 200 && app.running; i++) {
        iterate(20);
        if (strstr(gtk_label_get_text(GTK_LABEL(app.step)), T("Copying", "Copia"))) {
            if (!saw_copy)
                note_texts();
            saw_copy = TRUE;
        }
        best = MAX(best, gtk_progress_bar_get_fraction(GTK_PROGRESS_BAR(app.progress)));
    }
    iterate(100);
    CHECK(!app.running, "never finished");
    CHECK(!*gtk_entry_get_text(GTK_ENTRY(named("password"))) && !*gtk_entry_get_text(GTK_ENTRY(named("password-again"))),
          "the password stays in the window");
    CHECK(!on_delete(), "the window cannot be closed at the end");
    if (g_strcmp0(mode, "early") != 0) {
        CHECK(saw_copy, "the copying step was never shown");
        CHECK(best >= 0.55 - 1e-9, "progress never moved: %.2f", best);
    }

    g_autofree char *log = fake_log();
    CHECK(strstr(log, "arg=--disk\narg=/dev/vda\n"), "disk not passed: %s", log);
    CHECK(strstr(log, "arg=--hostname\narg=testbox\n"), "name not passed: %s", log);
    CHECK(strstr(log, "arg=--yes\n"), "--yes not passed: %s", log);
    CHECK(strstr(log, "arg=--expect-id\narg=21474836480_SN-VDA\n"), "the disk's id not passed: %s", log);
    CHECK(!strstr(log, "SN-SDB"), "the wrong disk's id passed: %s", log);
    CHECK(!strstr(log, "arg=--autologin") == !autologin, "automatic login %s passed: %s",
          autologin ? "not" : "", log);
    CHECK(strstr(log, "password=se cret'1\n"), "password not passed as typed: %s", log);
    CHECK(strstr(log, "mode=600\n"), "password file readable by others: %s", log);
    CHECK(!strstr(log, "se cret'1\narg") && !strstr(log, "arg=se cret"), "password on the command line: %s", log);
    const char *file = strstr(log, "file=");
    if (file) {
        g_autofree char *path = g_strndup(file + 5, strcspn(file + 5, "\n"));
        CHECK(!g_file_test(path, G_FILE_TEST_EXISTS), "password file left behind: %s", path);
    }

    GtkTextIter a, b;
    gtk_text_buffer_get_bounds(app.log, &a, &b);
    g_autofree char *shown = gtk_text_buffer_get_text(app.log, &a, &b, FALSE);
    if (g_strcmp0(mode, "early") != 0) {
        CHECK(strstr(shown, "==> Copying the system"), "log lacks the steps: %s", shown);
        CHECK(!strstr(shown, " 55%"), "log keeps the rewritten progress lines: %s", shown);
        CHECK(strstr(shown, "100%"), "log lacks the last progress line: %s", shown);
    }
    CHECK(gtk_widget_get_visible(named("result")), "no result shown");
    note_texts();
    CHECK(!gtk_widget_get_visible(named("work-note")), "\"do not switch off\" still shown at the end");

    if (g_strcmp0(mode, "ok") == 0) {
        CHECK(g_strcmp0(text_of("result"), T("Installed", "Installato")) == 0,
              "result: %s", text_of("result"));
        CHECK(gtk_widget_get_visible(named("poweroff")), "no switch-off button after installing");
        CHECK(!gtk_expander_get_expanded(GTK_EXPANDER(named("details"))), "details open on success");
        /* Switching off: the command is waited for and a refusal is shown. */
        g_setenv("POWEROFF", "sh -c 'echo inhibited by test >&2; exit 1'", TRUE);
        gtk_button_clicked(GTK_BUTTON(named("poweroff")));
        CHECK(strstr(text_of("result-text"), "inhibited by test"), "a refused switch-off is not shown: %s",
              text_of("result-text"));
        CHECK(gtk_widget_get_sensitive(named("poweroff")), "switch-off button dead after a refusal");
        note_texts();
        g_autofree char *mark = g_build_filename(g_getenv("XDG_RUNTIME_DIR"), "off", NULL);
        g_autofree char *cmd = g_strdup_printf("touch %s", mark);
        g_setenv("POWEROFF", cmd, TRUE);
        gtk_button_clicked(GTK_BUTTON(named("poweroff")));
        CHECK(g_file_test(mark, G_FILE_TEST_EXISTS), "switch-off command not run");
    } else {
        gboolean late = g_strcmp0(mode, "late") == 0;
        CHECK(g_strcmp0(text_of("result"), T("Not installed", "Non installato")) == 0,
              "result: %s", text_of("result"));
        CHECK(strstr(text_of("result-text"), late ? "boot loader could not be installed" : "no longer the disk"),
              "reason not shown: %s", text_of("result-text"));
        CHECK(strstr(text_of("result-text"), late ? T("disk was erased", "disco è stato cancellato")
                                                  : T("Nothing was written", "Non è stato scritto niente")),
              "whether the disk was touched is not said right: %s", text_of("result-text"));
        CHECK(!gtk_widget_get_visible(named("poweroff")), "switch-off offered after a failure");
        CHECK(gtk_expander_get_expanded(GTK_EXPANDER(named("details"))), "details closed on failure");
    }
    g_application_quit(g_application_get_default());
    return G_SOURCE_REMOVE;
}

static void on_test_activate(GtkApplication *a)
{
    on_activate(a);
    g_idle_add(run, NULL);
}

/* The steps of the real script, each with its Italian. */
static int check_steps(const char *script)
{
    g_autofree char *text = NULL;
    int seen = 0;
    CHECK(g_file_get_contents(script, &text, NULL, NULL), "cannot read %s", script);
    g_setenv("LANG", "it_IT.UTF-8", TRUE);
    g_auto(GStrv) lines = g_strsplit(text ? text : "", "\n", -1);
    for (int i = 0; lines[i]; i++) {
        if (!g_str_has_prefix(lines[i], "say \""))
            continue;
        /* As printed: a disk in place of $disk, a number in place of $(( ... )). */
        g_autoptr(GRegex) sums = g_regex_new("\\$\\(\\(.*?\\)\\)", 0, 0, NULL);
        g_autofree char *plain = g_regex_replace_literal(sums, lines[i] + 5, -1, 0, "600", 0, NULL);
        g_auto(GStrv) parts = g_strsplit(plain, "$disk", -1);
        g_autofree char *step = g_strjoinv("/dev/vda", parts);
        if (g_str_has_suffix(step, "\""))
            step[strlen(step) - 1] = '\0';
        g_autofree char *said = step_text(step);
        CHECK(g_strcmp0(said, step) != 0, "a step without Italian: %s", step);
        CHECK(!strstr(step, "/dev/vda") || g_str_has_prefix(step, "Done") || strstr(said, "/dev/vda"),
              "the disk is lost in the Italian of: %s", step);
        seen++;
    }
    CHECK(seen >= 5, "only %d steps found in %s", seen, script);
    g_printerr("steps: %s (%d)\n", failures ? "FAILED" : "ok", seen);
    return failures ? 1 : 0;
}

int main(int argc, char **argv)
{
    mode = argc > 1 ? argv[1] : "ok";
    if (g_strcmp0(mode, "steps") == 0)
        return check_steps(argc > 2 ? argv[2] : "");
    g_autofree char *dir = g_dir_make_tmp("distro-gtk-XXXXXX", NULL);
    g_autofree char *log = g_build_filename(dir, "fake.log", NULL);
    g_file_set_contents(log, "", 0, NULL);
    g_setenv("FAKE_LOG", log, TRUE);
    g_setenv("XDG_RUNTIME_DIR", dir, TRUE);
    if (g_strcmp0(mode, "late") == 0 || g_strcmp0(mode, "early") == 0)
        g_setenv("FAKE_FAIL", mode, TRUE);
    if (g_strcmp0(mode, "nolist") == 0)
        g_setenv("FAKE_LIST_FAILS", "1", TRUE);
    GtkApplication *a = gtk_application_new("it.manzolo.DistroInstallTest", G_APPLICATION_NON_UNIQUE);
    g_signal_connect(a, "activate", G_CALLBACK(on_test_activate), NULL);
    g_application_run(G_APPLICATION(a), 1, argv);
    g_object_unref(a);
    g_printerr("%s: %s\n", mode, failures ? "FAILED" : "ok");
    return failures ? 1 : 0;
}
