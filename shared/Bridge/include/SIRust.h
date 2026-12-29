#ifndef SI_RUST_H
#define SI_RUST_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* Vault v1. Password bytes, 16-byte salt, separate 32-byte output. */
bool si_vault_derive_key(const uint8_t *password, size_t length, const uint8_t *salt, uint8_t *output);

typedef struct SIEngine SIEngine;
typedef struct SIWordSuggestion {
    const uint8_t *text;
    size_t bytes;
} SIWordSuggestion;
/* Input is borrowed UTF-8 for this call. Writes at most capacity views
   borrowed from the engine. Copy their UTF-8 bytes before closing it.
   Returns the number written, or zero for invalid input or no suggestions. */
size_t si_engine_next_words(const SIEngine *engine, const uint8_t *text, size_t len,
                            SIWordSuggestion *output, size_t capacity);
typedef struct SICandidates SICandidates;
typedef struct SIPrecedingTextCache SIPrecedingTextCache;
typedef struct SIConversionCache SIConversionCache;
typedef struct SIConversionWork SIConversionWork;
/* Grouped-key queries. One a..z bit mask per key (bits 0..25), at most 64 keys.
   Uppercase uses one bit per source key. Prefix consumed_keys are key counts;
   they are neither source byte offsets nor UTF-16 ranges.
   Both languages are queried. Results own UTF-8 buffers until freed; copy views
   before freeing. Work may be cancelled concurrently but must outlive the call. */
typedef struct SIGroupedCandidates SIGroupedCandidates;
typedef struct SIGroupedCandidateView {
    const uint8_t *text;
    size_t text_bytes;
    const uint8_t *spelling;
    size_t spelling_bytes;
    uint8_t language;
    size_t consumed_keys;
    double score_bits;
    size_t lexical_tokens;
} SIGroupedCandidateView;
SIGroupedCandidates *si_engine_grouped_candidates(const SIEngine *engine, const uint32_t *keys,
                                                 size_t count, uint64_t uppercase, bool prefixes,
                                                 const SIConversionWork *work);
size_t si_grouped_candidates_count(const SIGroupedCandidates *results);
bool si_grouped_candidates_get(const SIGroupedCandidates *results, size_t index, SIGroupedCandidateView *output);
void si_grouped_candidates_free(SIGroupedCandidates *results);
/* One bounded transient cache per client, and a separate work handle per request.
   Work retains the cache. Cancel may run concurrently; free only after all calls. */
SIConversionCache *si_conversion_cache_new(void);
void si_conversion_cache_free(SIConversionCache *cache);
SIConversionWork *si_conversion_work_new(const SIConversionCache *cache);
void si_conversion_work_cancel(const SIConversionWork *work);
bool si_conversion_work_is_cancelled(const SIConversionWork *work);
void si_conversion_work_free(SIConversionWork *work);
typedef struct SIAppLearning SIAppLearning;
size_t si_app_learning_snapshot_byte_limit(void);
/* App-model writer. Conversion snapshots use si_engine_load_app. Confine a handle to one worker.
   Observe offsets are UTF-8 bytes; count == 0 accepts NULL buffers and clears the previous snapshot.
   Returns -1 = error, 0 = no new observations, 1 = published. */
SIAppLearning *si_app_learning_open(const SIEngine *engine, const char *directory, const char *bundle);
void si_app_learning_close(SIAppLearning *handle);
/* Borrowed UTF-8 source identifiers are used only for transient deduplication. */
void si_app_learning_forget_source(SIAppLearning *handle, const char *source);
int32_t si_app_learning_observe(SIAppLearning *handle, const char *source,
                              const uint8_t *text, size_t len, const size_t *ends, size_t count);
/* Read immediately after a published observation. Counts occurrences before pruning. */
size_t si_app_learning_last_matched_words(const SIAppLearning *handle);

typedef struct SIUserPhrase {
    const uint8_t *spelling;
    size_t spelling_bytes;
    const uint8_t *text;
    size_t text_bytes;
    uint8_t language;
    bool pinned;
} SIUserPhrase;

typedef struct SILearnedToken {
    const uint8_t *spelling;
    size_t spelling_bytes;
    const uint8_t *text;
    size_t text_bytes;
    uint8_t language;
    double bonus;
} SILearnedToken;

typedef struct SILearnedPath {
    size_t consumed_bytes;
    const uint8_t *text;
    size_t text_bytes;
    uint8_t language;
    double frequency;
    double contextual;
} SILearnedPath;

typedef struct SIConversionBoundary {
    size_t source_bytes;
    size_t output_bytes;
} SIConversionBoundary;

typedef struct SICandidateView {
    const uint8_t *text;
    size_t text_bytes;
    size_t consumed_bytes;
    size_t lexical_tokens;
    double score_bits;
    double context_adjustment;
    uint8_t language;
    bool completion;
    const size_t *word_ends;
    size_t word_end_count;
    const size_t *source_boundaries;
    size_t source_boundary_count;
    const SIConversionBoundary *confirmation_boundaries;
    size_t confirmation_boundary_count;
    bool personal;
    bool preferred;
    bool verbatim;
    double token_bonus;
    double reranking_bonus;
} SICandidateView;

/* Compile-time si.conf limit, in UTF-16 units. No engine handle or file I/O. */
size_t si_preceding_text_utf16_limit(void);
/* One cache per client/session. Queries may share it concurrently; free only
   after all queries complete. Caches are transient and perform no file I/O. */
SIPrecedingTextCache *si_preceding_text_cache_new(void);
void si_preceding_text_cache_free(SIPrecedingTextCache *cache);

/* UTF-8 paths. Grams is optional. NULL indicates resources could not be loaded. */
SIEngine *si_engine_open(const char *lexicon, const char *grams);
/* Only for immutable app bundles fully validated during packaging. The cold
   payload is demand paged without a second checksum scan. Never change or
   truncate base.siindex while this engine or any derived engine lives. */
SIEngine *si_engine_open_indexed(const char *directory);
/* Drop idle lookup and gram caches. Safe alongside queries on a live handle. */
void si_engine_trim_caches(const SIEngine *engine);
/* Optional local model. Call with exclusive access before publishing the engine. */
// Model selection: 0 disables ranking, 1 selects Small, 2 selects Large.
bool si_engine_load_model(SIEngine *engine, const char *directory, uint8_t model);
bool si_engine_load_reranker(SIEngine *engine, const char *directory);
/* Thread-safe, in-memory selection: 0 off, 1 Small, 2 Large. A nonzero revision
   requires background work; zero means unchanged/invalid. Queries never load files. */
uint64_t si_engine_select_model(const SIEngine *engine, uint8_t model);
/* Serialize on a background worker. Drops old weights and loads only the selected
   model. NULL directory is valid when off. Superseded revisions cannot publish.
   Base and user engines share availability. Retain engine/path through this call. */
bool si_engine_load_selected_model(const SIEngine *engine, const char *directory,
                                   uint8_t model, uint64_t revision);
void si_engine_close(SIEngine *engine);
/* Profile I/O and index construction. Call away from the event handler.
   On success, release any non-NULL outputs with the matching close/free functions. */
typedef struct SIUserEntryView {
    const uint8_t *text;
    size_t text_bytes;
    const uint8_t *reading;
    size_t reading_bytes;
    uint32_t index; /* UINT32_MAX means no reading. */
    uint64_t count;
} SIUserEntryView;
typedef struct SIUserSummary {
    size_t words;
    size_t sequences;
} SIUserSummary;
/* Distinct user words and 2–5-word sequences, not occurrence totals.
   In-memory only; no vocabulary enumeration. NULL/no user model returns zeros. */
SIUserSummary si_engine_user_summary(const SIEngine *engine);
/* App-data snapshots open only existing profiles and outlive their source handle.
   Confine snapshots/pages to the storage worker. Strings use exact UTF-8 byte lengths. */
typedef struct SIAppData SIAppData;
typedef struct SIAppDataPage SIAppDataPage;
typedef struct SIAppDataSummary {
    uint64_t revision;
    uint64_t updated;
    size_t words;
    size_t grams;
} SIAppDataSummary;
typedef struct SIAppDataEntryView {
    size_t id; /* Snapshot-local, kind-local ordinal. Never reuse after refresh. */
    uint64_t count;
    size_t word_count;
} SIAppDataEntryView;
/* Linked profiles require the registered Main. The snapshot retains its own owner. */
SIAppData *si_app_data_open_with_base(const SIEngine *engine, const char *directory, const char *bundle);
SIAppData *si_app_data_open(const char *directory, const char *bundle);
void si_app_data_close(SIAppData *data);
bool si_app_data_summary(const SIAppData *data, SIAppDataSummary *summary);
/* kind: 0 vocabulary, 1 grams. At most 100 rows. NULL indicates an error.
   Pages own their rows independently of the snapshot; release every returned page. */
SIAppDataPage *si_app_data_page(SIAppData *data, uint8_t kind, const uint8_t *search,
                              size_t search_bytes, bool ascending, size_t offset, size_t limit);
void si_app_data_page_free(SIAppDataPage *page);
size_t si_app_data_page_total(const SIAppDataPage *page);
bool si_app_data_page_entry(const SIAppDataPage *page, size_t index, SIAppDataEntryView *view);
/* Returned slices borrow page until page_free. */
bool si_app_data_page_word(const SIAppDataPage *page, size_t index, size_t token, SIUserEntryView *view);
/* session may be NULL while learning is off. Returns 1 success, 0 stale, -1 failure.
   Word deletion also removes referencing grams and remaps surviving word IDs atomically. */
int32_t si_app_data_delete(const SIAppData *data, SIAppLearning *session, uint8_t kind, size_t id);
/* Returned slices borrow engine. Edits compare the exact old entry under the profile lock. */
bool si_engine_user_entry(const SIEngine *engine, size_t offset, SIUserEntryView *view);
bool si_engine_edit_user_entry_with_base(const SIEngine *engine, const char *profile,
                                         const SIUserEntryView *old_entry, const SIUserEntryView *new_entry);
bool si_engine_edit_user_entry(const char *profile, const SIUserEntryView *old_entry,
                               const SIUserEntryView *new_entry);
bool si_engine_load_user(const SIEngine *engine, const char *profile, SIEngine **out);
/* Background-only locked read of an existing app pair. Owns out independently of engine.
   Shares resident base/user query indexes, statistics and model resources; prepares only app data. */
bool si_engine_load_app(const SIEngine *engine, const char *directory, const char *bundle, SIEngine **out);
/* Up to 32 nonempty UTF-8 submissions totaling at most 128 KiB, with exclusive byte end offsets. */
bool si_engine_ingest_user(const SIEngine *engine, const char *profile, const char *batch_id,
                           const uint8_t *text, size_t length, const size_t *ends, size_t count);
bool si_engine_clear_user(const char *profile);

/* Configure off (0), conservative (1), or higher recall (2).
   Call with exclusive access away from the event handler. Suggestions require
   explicit selection. Existing engines default to off. */
bool si_engine_set_correction(SIEngine *engine, uint8_t mode);

typedef struct SICorrectionView {
    uint8_t kind; /* 2 missing, 3 neighboring, 4 adjacent swap */
    size_t word_start_bytes;
    size_t word_end_bytes;
} SICorrectionView;
/* Returns false for ordinary candidates and leaves the view untouched. */
bool si_candidates_get_correction(const SICandidates *results, size_t index, SICorrectionView *view);

/* Language bits are 1 for Chinese and 2 for English. Offsets count UTF-8 bytes.
   A null preceding_text means unavailable. A nonnull zero-length prefix confirms field start. */
SICandidates *si_engine_candidates(const SIEngine *engine, const uint8_t *text,
                                   size_t length, const uint8_t *preceding_text,
                                   size_t preceding_length, uint8_t languages, bool preview,
                                   const SIUserPhrase *phrases, size_t phrase_count,
                                   const SILearnedToken *tokens, size_t token_count,
                                   const SILearnedPath *paths, size_t path_count);
/* Per-query mode, using the same values as si_engine_set_correction. */
SICandidates *si_engine_candidates_for_mode(const SIEngine *engine, const uint8_t *text,
                                   size_t length, const uint8_t *preceding_text,
                                   size_t preceding_length, uint8_t languages, bool preview,
                                   const SIUserPhrase *phrases, size_t phrase_count,
                                   const SILearnedToken *tokens, size_t token_count,
                                   const SILearnedPath *paths, size_t path_count, uint8_t mode,
                                   bool rerank);
/* Optional client-owned preceding-text cache. Same inputs/results as for_mode;
   exact fragment bytes and immutable engine/config identity guard every hit. */
SICandidates *si_engine_candidates_with_context_cache(const SIEngine *engine, const uint8_t *text,
                                   size_t length, const uint8_t *preceding_text,
                                   size_t preceding_length, uint8_t languages, bool preview,
                                   const SIUserPhrase *phrases, size_t phrase_count,
                                   const SILearnedToken *tokens, size_t token_count,
                                   const SILearnedPath *paths, size_t path_count, uint8_t mode,
                                   uint8_t model, const SIPrecedingTextCache *cache);
/* Same request with cooperative cancellation and client-owned search reuse. */
SICandidates *si_engine_candidates_with_work(const SIEngine *engine, const uint8_t *text,
                                   size_t length, const uint8_t *preceding_text,
                                   size_t preceding_length, uint8_t languages, bool preview,
                                   const SIUserPhrase *phrases, size_t phrase_count,
                                   const SILearnedToken *tokens, size_t token_count,
                                   const SILearnedPath *paths, size_t path_count, uint8_t mode,
                                   uint8_t model, const SIPrecedingTextCache *cache, const SIConversionWork *work);
bool si_engine_has_english_word_prefix(const SIEngine *engine, const uint8_t *text,
                                       size_t length, size_t minimum);
size_t si_candidates_count(const SICandidates *results);
/* Borrowed candidate text is valid until si_candidates_free. */
bool si_candidates_get(const SICandidates *results, size_t index, SICandidateView *view);
void si_candidates_free(SICandidates *results);

/* Stateless platform-independent presentation policy; no engine handle needed.
   All strings are borrowed UTF-8 with explicit byte lengths (embedded NUL allowed).
   Identity includes language, punctuation identity and consumed span. Comparison
   keys use canonical Unicode equivalence; committed text remains byte-exact.
   consumed_bytes is SIZE_MAX for whole input, otherwise an exact UTF-8 source
   boundary in merge. Shortlist/leader need only consistently ordered source spans.
   Scores must be finite. Flags below describe semantic evidence, not UI layout. */
enum {
    SI_PRESENTATION_PREFERRED = 1,
    SI_PRESENTATION_REMEMBERED = 1 << 1,
    SI_PRESENTATION_PERSONAL = 1 << 2,
    SI_PRESENTATION_PUNCTUATION = 1 << 3,
    SI_PRESENTATION_COMPLETION = 1 << 4,
    SI_PRESENTATION_VERBATIM = 1 << 5,
    SI_PRESENTATION_CORRECTED = 1 << 6,
    SI_PRESENTATION_CHINESE_SENTENCE = 1 << 7
};
typedef struct SIPresentationCandidate {
    const uint8_t *identity;
    size_t identity_bytes;
    const uint8_t *text;
    size_t text_bytes;
    size_t consumed_bytes;
    size_t lexical_tokens;
    double lexical_score;
    double statistical_score;
    double reranking_bonus;
    uint32_t flags;
    uint8_t language; /* 0 literal, 1 Chinese, 2 English, 3 mixed */
    bool has_statistical_score;
} SIPresentationCandidate;
typedef struct SIPresentationRow {
    size_t index;
    size_t lexical_tokens;
    double presentation_score;
    bool remembered;
    bool chinese_sentence;
} SIPresentationRow;
typedef struct SIPresentationLimits { size_t ordinary; size_t words; } SIPresentationLimits;
typedef struct SIPresentationResult SIPresentationResult;
SIPresentationLimits si_presentation_limits(void);
/* Language mask: Chinese=1, English=2. NULL means invalid input. Non-NULL
   results are owned and must be freed; rows reference original input indices. */
SIPresentationResult *si_presentation_merge(const uint8_t *input, size_t input_bytes,
    uint8_t languages, bool coverage_order, const SIPresentationCandidate *candidates, size_t count);
SIPresentationResult *si_presentation_shortlist(const SIPresentationCandidate *candidates, size_t count);
/* SIZE_MAX means empty or invalid. Does not include character-model rewards. */
size_t si_presentation_statistical_leader(const SIPresentationCandidate *candidates, size_t count);
double si_presentation_coverage_bonus(const uint8_t *spelling, size_t spelling_bytes, bool literal, bool verbatim);
size_t si_presentation_count(const SIPresentationResult *result);
bool si_presentation_get(const SIPresentationResult *result, size_t index, SIPresentationRow *out);
void si_presentation_free(SIPresentationResult *result);

#endif
