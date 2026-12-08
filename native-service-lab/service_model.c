/* Host-only service lifecycle model. No device APIs, filesystem access, or policy. */
#include <stdio.h>
#include <string.h>
#include <signal.h>
#include <poll.h>
#include <unistd.h>
#include <errno.h>

static volatile sig_atomic_t stopped = 0;
static void on_stop(int sig) { stopped = sig; }
static int status(const char *state, unsigned seq, unsigned failures, const char *reason) {
    if (printf("{\"state\":\"%s\",\"sequence\":%u,\"consecutiveFailures\":%u,\"reason\":\"%s\",\"synthetic\":true,\"policyApplied\":false,\"automaticService\":false}\n", state, seq, failures, reason) < 0) return 0;
    return fflush(stdout) == 0;
}
int main(int argc, char **argv) {
    if (argc != 2 || strcmp(argv[1], "--simulate") != 0) return 2;
    struct sigaction sa = {0};
    sa.sa_handler = on_stop;
    sigemptyset(&sa.sa_mask);
    if (sigaction(SIGINT, &sa, NULL) || sigaction(SIGTERM, &sa, NULL)) return 1;
    unsigned seq = 0, failures = 0;
    int ready = 0, seen_valid = 0, code = 0;
    const char *reason = "eof";
    char line[64];
    size_t used = 0;
    if (!status("starting", seq++, failures, "manual_test")) return 1;
    while (!stopped && seq <= 100) {
        struct pollfd input = {STDIN_FILENO, POLLIN, 0};
        int rc = poll(&input, 1, 100);
        if (stopped) break;
        if (rc < 0 && errno == EINTR) continue;
        if (rc < 0) { code = 1; reason = "input_error"; break; }
        if (!rc) continue;
        char c;
        ssize_t n = read(STDIN_FILENO, &c, 1);
        if (n < 0 && errno == EINTR) continue;
        if (n < 0) { code = 1; reason = "input_error"; break; }
        if (!n) { if (used) { code = 2; reason = "invalid_event"; } break; }
        if (used >= sizeof line - 1 || c == '\0') { code = 2; reason = "invalid_event"; break; }
        line[used++] = c;
        if (c != '\n') continue;
        line[used] = '\0'; used = 0;
        if (!strcmp(line, "stop\n")) { reason = "requested"; break; }
        if (!strcmp(line, "valid\n")) {
            const char *event = failures ? "recovered" : (ready ? "steady" : "ready");
            failures = 0; ready = 1; seen_valid = 1;
            if (!status(event, seq++, failures, "fixture_valid")) return 1;
        } else if (!strcmp(line, "invalid\n") || !strcmp(line, "missing\n")) {
            failures++; ready = 0;
            if (!status("degraded", seq++, failures, !strcmp(line, "invalid\n") ? "fixture_invalid" : "fixture_missing")) return 1;
        } else { code = 2; reason = "invalid_event"; break; }
    }
    if (stopped) { code = 128 + stopped; reason = "signal"; }
    else if (seq > 100) { code = 4; reason = "sample_limit"; }
    else if (!code && failures) { code = 4; reason = "unresolved_failure"; }
    else if (!code && !seen_valid) { code = 4; reason = "no_valid_sample"; }
    if (!status("stopping", seq++, failures, reason) || !status("stopped", seq, failures, reason)) return 1;
    return code;
}
