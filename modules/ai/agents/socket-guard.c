#define _GNU_SOURCE
#include <err.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/landlock.h>
#include <linux/openat2.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <unistd.h>

// Pin the socket inode. The agent can write its cache, so never follow a
// symlink there or grant access to the whole directory.
static void allow_socket(int ruleset, const char *path, int optional) {
    const struct open_how how = {
        .flags = O_PATH | O_CLOEXEC,
        .resolve = RESOLVE_NO_SYMLINKS,
    };
    int fd = syscall(SYS_openat2, AT_FDCWD, path, &how, sizeof(how));
    if (fd < 0 && optional && errno == ENOENT)
        return;
    if (fd < 0)
        err(1, "open %s", path);
    struct stat st;
    if (fstat(fd, &st) < 0 || !S_ISSOCK(st.st_mode) || st.st_nlink != 1)
        errx(1, "expected a single-link Unix socket at %s", path);
    const struct landlock_path_beneath_attr rule = {
        .allowed_access = LANDLOCK_ACCESS_FS_RESOLVE_UNIX,
        .parent_fd = fd,
    };
    if (syscall(SYS_landlock_add_rule, ruleset, LANDLOCK_RULE_PATH_BENEATH, &rule, 0) < 0)
        err(1, "allow %s", path);
    close(fd);
}

int main(int argc, char **argv) {
    if (argc < 4)
        errx(1, "usage: socket-guard NIX_SOCKET SCCACHE_SOCKET PROGRAM [ARG...]");
    if (syscall(SYS_landlock_create_ruleset, NULL, 0, LANDLOCK_CREATE_RULESET_VERSION) < 9)
        errx(1, "implementer requires Landlock ABI 9 or newer");
    const struct landlock_ruleset_attr policy = {
        .handled_access_fs = LANDLOCK_ACCESS_FS_RESOLVE_UNIX,
        .scoped = LANDLOCK_SCOPE_ABSTRACT_UNIX_SOCKET,
    };
    int fd = syscall(SYS_landlock_create_ruleset, &policy, sizeof(policy), 0);
    if (fd < 0)
        err(1, "create socket policy");
    allow_socket(fd, argv[1], 0);
    // A server started by this session is already inside the Landlock domain.
    allow_socket(fd, argv[2], 1);
    if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) < 0 ||
        syscall(SYS_landlock_restrict_self, fd, 0) < 0)
        err(1, "apply socket policy");
    close(fd);
    execv(argv[3], argv + 3);
    err(1, "exec %s", argv[3]);
}
