// Bridge probe. Run from the staged SIEngine directory, in a
// separate process per trial. All spellings and contexts are synthetic.
#include "SIRust.h"
#include <TargetConditionals.h>
#if TARGET_OS_OSX
#include <libproc.h>
#endif
#include <limits.h>
#include <sys/stat.h>
#include <mach/mach.h>
#include <unistd.h>
#include <malloc/malloc.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static const char *queries[] = {
    "n", "ni", "nih", "niha", "nihao", "nihaos", "nihaoshi", "nihaoshijie",
    "shijie", "input", "pinyin", "zhongguo", "shurufa", "jintiantianqi", "gōng",
    "women", "shi", "hello", "shanghaishi", "mingtian", "beijing", "zaijian",
    "bu", "keyi", "wode", "jintian", "wowant", "zhege", "xiangmu", "dianying",
    "ta", "keshi", "daxue", "guanyu", "apple", "zhongwen", "wenjian", "xian",
    "xi'an", "SwiftUI", "nihaoMac", "lv", "lü", "nu:e", "zzzz", "zhongwenshurufa"
};

static double now_ms(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6;
}

static void memory(const char *phase) {
    task_vm_info_data_t vm = {0};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &count) != KERN_SUCCESS) {
        exit(1);
    }
    malloc_statistics_t heap = {0};
    malloc_zone_statistics(NULL, &heap);
    task_events_info_data_t events = {0};
    count = TASK_EVENTS_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_EVENTS_INFO, (task_info_t)&events, &count) != KERN_SUCCESS) {
        exit(1);
    }
    printf("%s external=%.2f MiB faults=%d pageins=%d ", phase,
           vm.external / 1048576., events.faults, events.pageins);
#if TARGET_OS_OSX
    struct rusage_info_v4 usage = {0};
    if (proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&usage) == 0) {
        printf("disk_read=%.2f MiB ", usage.ri_diskio_bytesread / 1048576.);
    }
#endif
    printf("heap=%.2f footprint=%.2f peak=%.2f MiB\n",
           heap.size_in_use / 1048576., vm.phys_footprint / 1048576.,
           vm.ledger_phys_footprint_peak / 1048576.);
}

// Write the complete result without addresses or structure padding for cmp.
#define EMIT(value) fwrite(&(value), sizeof(value), 1, output)
static void record(FILE *output, SICandidates *results) {
    size_t count = si_candidates_count(results);
    EMIT(count);
    for (size_t i = 0; i < count; i++) {
        SICandidateView v;
        if (!si_candidates_get(results, i, &v)) exit(1);
        EMIT(v.text_bytes);
        fwrite(v.text, 1, v.text_bytes, output);
        EMIT(v.consumed_bytes);
        EMIT(v.lexical_tokens);
        EMIT(v.score_bits);
        EMIT(v.context_adjustment);
        EMIT(v.language);
        EMIT(v.completion);
        EMIT(v.word_end_count);
        if (v.word_end_count) fwrite(v.word_ends, sizeof(size_t), v.word_end_count, output);
        EMIT(v.source_boundary_count);
        if (v.source_boundary_count) fwrite(v.source_boundaries, sizeof(size_t), v.source_boundary_count, output);
        EMIT(v.confirmation_boundary_count);
        for (size_t j = 0; j < v.confirmation_boundary_count; j++) {
            EMIT(v.confirmation_boundaries[j].source_bytes);
            EMIT(v.confirmation_boundaries[j].output_bytes);
        }
        EMIT(v.personal);
        EMIT(v.preferred);
        EMIT(v.verbatim);
        EMIT(v.token_bonus);
        EMIT(v.reranking_bonus);
        SICorrectionView correction;
        bool corrected = si_candidates_get_correction(results, i, &correction);
        EMIT(corrected);
        if (corrected) {
            EMIT(correction.kind);
            EMIT(correction.word_start_bytes);
            EMIT(correction.word_end_bytes);
        }
    }
}

static int compare(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}

// Seed once in a new private directory. Use separate processes to measure
// reloads, so allocations from training do not affect the resident totals.
static void seed_profiles(SIEngine *base, const char *user, const char *app) {
    uint8_t text[4 * (0x7600 - 0x4e00)];
    size_t length = 0;
    for (unsigned cp = 0x4e00; cp < 0x7600; cp++) {
        if (length) text[length++] = ' ';
        text[length++] = 0xe0 | (cp >> 12);
        text[length++] = 0x80 | ((cp >> 6) & 63);
        text[length++] = 0x80 | (cp & 63);
    }
    if (!si_engine_ingest_user(base, user, "batch", text, length, &length, 1)) exit(1);
    SIAppLearning *writer = si_app_learning_open(base, app, "shared");
    if (!writer || si_app_learning_observe(writer, "synthetic", text, length, &length, 1) != 1)
        exit(1);
    si_app_learning_close(writer);
}

static SIEngine *load_profiles(SIEngine *base, const char *directory, bool seed) {
    char user[PATH_MAX], app[PATH_MAX];
    if (strlen(directory) + sizeof("/bench.si-user") > PATH_MAX) exit(1);
    snprintf(user, sizeof(user), "%s/bench.si-user", directory);
    snprintf(app, sizeof(app), "%s/shared", directory);
    if (seed) {
        if (mkdir(directory, 0700)) exit(1);
        seed_profiles(base, user, app);
    }
    SIEngine *personal = NULL, *combined = NULL;
    double start = now_ms();
    if (!si_engine_load_user(base, user, &personal) || !personal ||
        !si_engine_load_app(personal, app, "shared", &combined) || !combined) exit(1);
    printf("profiles_ms=%.3f\n", now_ms() - start);
    si_engine_close(personal);
    si_engine_close(base);
    memory("profiles");
    return combined;
}

int main(int argc, char **argv) {
    const bool no_model = argc > 1 && !strcmp(argv[1], "--no-model");
    if (no_model) {
        argc--;
        argv++;
    }
    if ((argc != 3 && argc != 5) || (strcmp(argv[1], "owned") && strcmp(argv[1], "mapped")) ||
        (argc == 5 && (strcmp(argv[3], "seed") && strcmp(argv[3], "reload")))) {
        fprintf(stderr, "Usage: probe [--no-model] owned|mapped <new-result-file> [seed|reload <synthetic-directory>]\n");
        return 2;
    }
    FILE *output = fopen(argv[2], "wbx");
    if (!output) return 1;
#if TARGET_OS_SIMULATOR
    // simctl spawn does not inherit the caller's working directory.
    const char *resources = getenv("SI_ENGINE_RESOURCE_DIRECTORY");
    if (resources && chdir(resources) != 0) {
        perror("SI_ENGINE_RESOURCE_DIRECTORY");
        return 1;
    }
#endif
    memory("initial");
    double start = now_ms();
    SIEngine *engine = !strcmp(argv[1], "mapped") ? si_engine_open_indexed(".")
                                                 : si_engine_open("main.silex", "words.sigram");
    if (!engine) return 1;
    printf("open_ms=%.3f\n", now_ms() - start);
    memory("open");
    if (argc == 5) engine = load_profiles(engine, argv[4], !strcmp(argv[3], "seed"));
    const uint8_t model = no_model ? 0 : 2;
    if (model) {
        uint64_t rev = si_engine_select_model(engine, model);
        if (!si_engine_load_selected_model(engine, "RerankerLarge", model, rev)) return 1;
        memory("model");
    }
    SIConversionCache *cache = si_conversion_cache_new();
    enum { per_pass = sizeof(queries) / sizeof(*queries), trials = 20 * per_pass };
    double times[trials], first_pass[per_pass];
    for (size_t i = 0; i < trials + per_pass; i++) {
        const char *p = queries[i % per_pass];
        const char *context = i % 2 ? "今天" : "test";
        start = now_ms();
        SIConversionWork *work = si_conversion_work_new(cache);
        SICandidates *results = si_engine_candidates_with_work(engine, (const uint8_t *)p,
            strlen(p), (const uint8_t *)context, strlen(context), 3, false,
            NULL, 0, NULL, 0, NULL, 0, 1, model, NULL, work);
        double elapsed = now_ms() - start;
        if (!results) return 1;
        if (!i) printf("first_ms=%.3f\n", elapsed);
        if (i < per_pass) {
            first_pass[i] = elapsed;
            record(output, results);
        } else {
            times[i - per_pass] = elapsed;
        }
        si_candidates_free(results);
        si_conversion_work_free(work);
        if (i + 1 == per_pass) memory("pass");
    }
    memory("warm");
    qsort(first_pass, per_pass, sizeof(double), compare);
    printf("first_pass_p50_ms=%.3f first_pass_p95_ms=%.3f\n",
           first_pass[per_pass / 2], first_pass[per_pass * 95 / 100]);
    qsort(times, trials, sizeof(double), compare);
    printf("queries=%d p50_ms=%.3f p95_ms=%.3f p99_ms=%.3f\n",
           trials, times[trials / 2], times[trials * 95 / 100], times[trials * 99 / 100]);
    si_conversion_cache_free(cache);
    si_engine_close(engine);
    return ferror(output) || fclose(output);
}
