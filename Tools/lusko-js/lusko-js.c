// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The only way Lusko runs qjs (docs/lusko/WPI-DOWNLOADER.md section 14). yt-dlp hands the JavaScript runtime
// code that YouTube serves, and qjs can start programs and read files, so this starts the qjs beside it
// inside a deny-by-default sandbox. yt-dlp calls it two ways and nothing else is accepted:
//     lusko-js --help
//     lusko-js --script <file>
// If the sandbox cannot be applied, nothing runs. yt-dlp treats any stderr output as a failure, so this
// prints only when it refuses.
#include <limits.h>
#include <mach-o/dyld.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// QJS and SCRIPT arrive as sandbox parameters, never pasted into this text.
static const char profile[] =
    "(version 1)"
    "(deny default)"
    "(allow process-exec (literal (param \"QJS\")))"
    // The system's own libraries, and the two files. Nothing of the user's.
    "(allow file-read* (literal \"/\") (subpath \"/usr/lib\") (subpath \"/System/Library\")"
    " (subpath \"/System/Volumes/Preboot/Cryptexes\") (literal \"/dev/null\") (literal \"/dev/urandom\")"
    " (literal (param \"QJS\")) (literal (param \"SCRIPT\")))"
    "(allow file-read-metadata)"
    "(allow file-write-data (literal \"/dev/null\"))"
    "(allow sysctl-read)";

static int refuse(const char *why) {
    fprintf(stderr, "lusko-js: %s\n", why);
    return 126;
}

int main(int argc, char **argv) {
    int help = argc == 2 && strcmp(argv[1], "--help") == 0;
    if (!help && !(argc == 3 && strcmp(argv[1], "--script") == 0))
        return refuse("only --help and --script <file> are accepted");

    char raw[PATH_MAX], self[PATH_MAX], qjs[PATH_MAX], script[PATH_MAX];
    uint32_t size = sizeof raw;
    if (_NSGetExecutablePath(raw, &size) != 0 || !realpath(raw, self)) return refuse("cannot find myself");
    char *slash = strrchr(self, '/');
    if (!slash) return refuse("cannot find myself");
    *slash = '\0';
    if (snprintf(raw, sizeof raw, "%s/qjs", self) >= (int)sizeof raw || !realpath(raw, qjs))
        return refuse("qjs is missing");
    // The sandbox matches resolved paths (/var is /private/var).
    if (!realpath(help ? qjs : argv[2], script)) return refuse("no such script");

    char qjs_param[PATH_MAX + 8], script_param[PATH_MAX + 8];
    snprintf(qjs_param, sizeof qjs_param, "QJS=%s", qjs);
    snprintf(script_param, sizeof script_param, "SCRIPT=%s", script);

    char *args[] = { "sandbox-exec", "-D", qjs_param, "-D", script_param, "-p", (char *)profile,
                     qjs, help ? "--help" : "--script", help ? NULL : script, NULL };
    char *environment[] = { NULL };   // nothing for a script to read out of it
    for (int fd = 3, max = getdtablesize(); fd < max; fd++) close(fd);
    execve("/usr/bin/sandbox-exec", args, environment);
    return refuse("cannot start the sandbox");
}
