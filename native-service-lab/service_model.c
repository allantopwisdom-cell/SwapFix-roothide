/* Host-only lifecycle model, shared by text and plist fixture adapters. */
#include "service_model.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <poll.h>
#include <unistd.h>
#include <errno.h>
#include <time.h>
#include <stdint.h>

/* Host fixture deadline; not a production daemon scheduler. */
static int64_t monotonic_ms(void) {
    struct timespec t;
    if (clock_gettime(CLOCK_MONOTONIC, &t)) return -1;
    return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}
static volatile sig_atomic_t stopped = 0;
static void on_stop(int sig) { stopped = sig; }
static int status(const char *state, unsigned seq, unsigned failures, const char *reason,
                  unsigned revision, unsigned changes, ModelStatusSink sink) {
    char output[512];
    int n = snprintf(output, sizeof output,
        "{\"state\":\"%s\",\"sequence\":%u,\"consecutiveFailures\":%u,\"reason\":\"%s\",\"configurationRevision\":%u,\"configurationChanges\":%u,\"synthetic\":true,\"policyApplied\":false,\"automaticService\":false}\n",
        state, seq, failures, reason, revision, changes);
    if (n < 0 || (size_t)n >= sizeof output) return 0;
    if (sink && !sink(output, (size_t)n)) {
        fprintf(stderr, "status_sink_failed sequence=%u\n", seq);
        return 0;
    }
    if (fwrite(output, 1, (size_t)n, stdout) != (size_t)n || fflush(stdout) != 0) {
        fprintf(stderr, "status_output_failed sequence=%u\n", seq);
        return 0;
    }
    return 1;
}
int service_model_run(size_t max_line, ModelClassifier classify, ModelStatusSink sink) {
    if (!classify || max_line < 2 || max_line > 1400000) return 2;
    char *line = malloc(max_line + 1);
    if (!line) return 1;
    stopped = 0;
    struct sigaction sa = {0};
    sa.sa_handler = on_stop;
    sigemptyset(&sa.sa_mask);
    if (sigaction(SIGINT, &sa, NULL) || sigaction(SIGTERM, &sa, NULL)) { free(line); return 1; }
    struct sigaction ignore = {0};
    ignore.sa_handler = SIG_IGN;
    sigemptyset(&ignore.sa_mask);
    if (sigaction(SIGPIPE, &ignore, NULL)) { free(line); return 1; }
    int64_t start = monotonic_ms();
    if (start < 0) { free(line); return 1; }
    unsigned seq = 0, failures = 0, revision = 0, changes = 0;
    int ready = 0, seen_valid = 0, code = 0;
    const char *reason = "eof";
    size_t used = 0;
    if (!status("starting", seq++, failures, "manual_test", revision, changes, sink)) { free(line); return 1; }
    while (!stopped && seq <= 100) {
        int64_t now = monotonic_ms();
        if (now < 0) { code = 1; reason = "clock_error"; break; }
        if (now - start >= 3000) { code = 4; reason = "fixture_deadline"; break; }
        struct pollfd input = {STDIN_FILENO, POLLIN, 0};
        int rc = poll(&input, 1, 100);
        if (stopped) break;
        if (rc < 0 && errno == EINTR) continue;
        if (rc < 0) { code = 1; reason = "input_error"; break; }
        if (!rc) continue;
        char byte;
        ssize_t n = read(STDIN_FILENO, &byte, 1);
        if (n < 0 && errno == EINTR) continue;
        if (n < 0) { code = 1; reason = "input_error"; break; }
        if (!n) { if (used) { code = 2; reason = "invalid_event"; } break; }
        if (used >= max_line || byte == '\0') { code = 2; reason = "invalid_event"; break; }
        line[used++] = byte;
        if (byte != '\n') continue;
        line[used] = '\0';
        ModelEvent event = classify(line, used);
        used = 0;
        if (event == MODEL_STOP) { reason = "requested"; break; }
        if (event == MODEL_VALID || event == MODEL_CHANGED) {
            int changed = event == MODEL_CHANGED && seen_valid;
            if (!seen_valid || changed) revision++;
            if (changed) changes++;
            const char *state = failures ? "recovered" : (changed ? "configuration_changed" : (ready ? "steady" : "ready"));
            failures = 0; ready = 1; seen_valid = 1;
            if (!status(state, seq++, failures, changed ? "fixture_changed" : "fixture_valid", revision, changes, sink)) { free(line); return 1; }
        } else if (event == MODEL_INVALID || event == MODEL_MISSING) {
            failures++; ready = 0;
            if (!status("degraded", seq++, failures, event == MODEL_INVALID ? "fixture_invalid" : "fixture_missing", revision, changes, sink)) { free(line); return 1; }
        } else { code = 2; reason = "invalid_event"; break; }
    }
    if (stopped) { code = 128 + stopped; reason = "signal"; }
    else if (seq > 100) { code = 4; reason = "sample_limit"; }
    else if (!code && failures) { code = 4; reason = "unresolved_failure"; }
    else if (!code && !seen_valid) { code = 4; reason = "no_valid_sample"; }
    if (!status("stopping", seq++, failures, reason, revision, changes, sink) || !status("stopped", seq, failures, reason, revision, changes, sink)) code = 1;
    free(line);
    return code;
}
#ifndef SERVICE_MODEL_LIBRARY
static ModelEvent classify_text(const char *line, size_t length) {
    (void)length;
    if (!strcmp(line, "valid\n")) return MODEL_VALID;
    if (!strcmp(line, "invalid\n")) return MODEL_INVALID;
    if (!strcmp(line, "missing\n")) return MODEL_MISSING;
    if (!strcmp(line, "stop\n")) return MODEL_STOP;
    return MODEL_BAD_EVENT;
}
int main(int argc, char **argv) {
    if (argc != 2 || strcmp(argv[1], "--simulate") != 0) return 2;
    return service_model_run(63, classify_text, NULL);
}
#endif
