// Runs its arguments as a command and waits for it. It only exists for its file name: Activity
// Monitor names a process after its executable, so the job would show as "uv" (a script as "bash").
// install-collector builds it as build/runsteady-usage-collector.
#include <spawn.h>
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>

extern char **environ;

int main(int argc, char **argv) {
    if (argc < 2) return 64;
    pid_t pid;
    int status, error = posix_spawnp(&pid, argv[1], NULL, NULL, argv + 1, environ);
    if (error) {
        fprintf(stderr, "%s: %s\n", argv[1], strerror(error));
        return 127;
    }
    if (waitpid(pid, &status, 0) < 0) return 71;
    return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
}
