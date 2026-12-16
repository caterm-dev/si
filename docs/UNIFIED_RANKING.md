# Candidate ranking

## Rust search

The Rust engine loads a count-based `.silex` lexicon and can load a paired
`.sigram` file keyed by that lexicon's word IDs. It scores exact matches,
completions and constructed paths using word frequencies and spelling costs.
Frequencies divide each word's count by the total across languages in its
lexicon. Base grams add a capped, joint-count-weighted log-probability-ratio
reward. Each position uses the larger matching trigram or discounted bigram
reward, without summing them. When neither matches, a bounded confidence-gated
backoff penalty applies when both words
have enough exact-token corpus evidence. Sparse missing records stay neutral.
A sparse or zero-reward trigram cannot block a stronger bigram.
Defaults `k=10`, `cap=8` bits and `d=0.7` live under
`[statistical_scoring]` in `config/si.conf`. User grams retain their separate
bounded probability boosts. Word IDs stay in the same history
through Chinese and English transitions. See [Rust conversion](ARCHITECTURE.md#rust-conversion).

Chinese and English matches share one bounded search, with mixed paths
available when both languages are enabled. Direct dictionary matches are
available independently of the beam. The app's candidate window uses full
conversion. The offline preview search uses a smaller beam. Composed
search can miss exact outputs.
Ordinary macOS conversion can also send the full preceding field text to the
local engine. Rust uses the last sentence's ending word history to adjust the
score of the first word before pruning, independently of Personal Learning.
The separate [offline models](../llm/README.md) have their own evaluation
workflows.

## Source spans and Personal Learning

A prefix's score uses only the spelling it consumes. For example, the
lexical score of `词` for the `ci` prefix of `cichuxiande` is the same
as for standalone `ci`. Confirming it leaves `chuxiande` editable.
Apostrophes and ü/v/u: spellings keep their original source boundaries.

Rust accepts eligible length-weighted token and exact consumed-spelling
preferences before pruning. Their maximum contributes up to 32 frequency
points, and the base search retains alternatives independently. Swift resolves consented preference records into transient statistical inputs.
Rust applies final merging, ordering, coverage rewards and shortlisting. The macOS input window uses the contextual
statistical score. In coverage-adjusted order, the shared core also adds
five presentation points for each matched ASCII letter, ASCII digit or ü in
the consumed source. The literal and paths containing unrecognized verbatim
spans receive no coverage reward. Learned whole-spelling corrections and explicit personal pins
receive their placement described in [Personal Learning](ARCHITECTURE.md#personal-learning).

## Merge and candidate window

`si_engine::presentation` merges by candidate identity, including language,
canonically equivalent output and consumed span, preserving the winning exact bytes. Pins have priority, followed by a remembered exact
whole-spelling choice. Ordinary complete results precede prefixes, and
longer consumed prefix spans precede shorter spans. Within the same span,
score and then identity determine the order. Nonempty input always retains
its exact spelling as the final literal candidate.

The window uses a 27-result ordinary budget that includes the literal,
without checking system font coverage. Generated exact Chinese
dictionary characters remain pageable beyond that budget. Statistical leaders
have no reserved slots. Only the original first four ranked positions admit
constructed sentences, multiword prefixes, corrections and completions.
Lower-ranked whole results do not fill spare ordinary slots. At most nine
exact word choices (including prefixes and personal phrases) remain, in
engine order. Chinese dictionary characters and punctuation do not consume
the nine-word budget.
The engine and Settings preview have access to the full result set.
`si-cli candidates --list window` uses the same Rust policy on its conversion
results; `--list full` retains the complete results. Platform adapters retain
window layout, paging, selected indices, labels and event routing.
See [candidate presentation](ARCHITECTURE.md#candidate-presentation).

## Width-based window layout

Whole sentences, multiword prefixes, spelling corrections and completions in the
original four-choice head stay eligible regardless of output length or language.
The macOS window measures the actual candidate buttons against the available
screen width and reduces the page from six choices down to one before truncating
an oversized single choice. Other choices stay selectable by paging or expansion,
with the same ranking, identities and exact commit bytes. Layout does not remove
candidates from the shortlist or promote lower constructed results.
Exact word choices and Chinese dictionary characters retain their existing
budgets, and literal input remains selectable. Full conversion and Settings
previews keep all results. There is no window score-gap, relative-frequency,
character-count or completion-stem rule.

## Verification

Use the [Rust and bridge checks](TESTING.md#automated-checks) for synthetic
coverage of ranking, spelling, mixed output, learning and source spans.
The [ranking regression set](../eval/README.md) measures recall and ranking
within its explicit exported candidate pool.
