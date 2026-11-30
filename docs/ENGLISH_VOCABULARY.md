# English vocabulary maintenance

Edit the flat category CSVs in [Data/English](../Data/English/). Supply an
exact output `text`, a lowercase `reading`, and a nonnegative integer
`weight`. Keep the reading explicit for names and titles with punctuation,
spaces or digits. For a domain, the reading is the full lowercase hostname,
including its dots and any hyphens or digits. Case-distinct output forms
are distinct entries. Repeating an exact text/reading pair adds its counts.

The base uses the Wanxiang-derived English CSV from revision `20a5d03`.
The domain category includes Cloudflare Radar data under CC BY-NC 4.0. Bucket
membership records selection by the source and does not measure typing
frequency. Preserve the data terms and attribution when distributing
the vocabulary. [English dictionary notices](../mac/SI/Core/Resources/English/) · [Historical English attribution](../mac/SI/Resources/EnglishVocabularyNotices.txt) · [Historical frequency-data attribution](../mac/SI/Resources/RankingNotices.txt)

## Common English additions

[common.csv](../Data/English/common.csv) contains SI-authored additions,
including the article `a`. Continuous spelling such as `sendaenglish`
can produce `send a english`. Its position depends on search and
shortlisting. The movie category has its own CSV.

Use the same Rust compiler and validation commands as Chinese vocabulary.
[Build and validate the lexicon](CHINESE_VOCABULARY.md) · [Candidate ranking](UNIFIED_RANKING.md)

## Nasdaq stock symbols

[stocks.csv](../Data/English/stocks.csv) supplements the English vocabulary
with symbols from the official Nasdaq-listed securities directory. It preserves
uppercase output and uses lowercase readings, such as `AAPL,aapl,10`.
The snapshot includes ETFs, warrants and other non-test securities as well as
ordinary shares; it does not cover other exchanges' listings.

To regenerate, download `nasdaqlisted.txt` from the source URL in
[stocks.source.json](../Data/English/stocks.source.json). Parse the UTF-8
pipe-separated records, excluding the final `File Creation Time` row. Keep
only `Test Issue=N`, preserve `Symbol` as output text, and lowercase it for
the reading. Exclude exact text/reading pairs already present in the other
English category CSVs so their counts remain unchanged. Deduplicate symbols,
sort in ASCII order and write `text,reading,weight` with LF line endings.
New entries use the local-addition weight of 10, an editorial count rather
than a measured typing frequency. No market capitalization or trading volume
is used for ranking.

Update the source/output checksums, retrieval time, source footer, record
counts and overlap list in the metadata when refreshing the snapshot. Rebuild
and validate resources with the existing vocabulary workflow; dictionary
matches do not guarantee a particular candidate-window position. Ordinary
conversion does not fetch listings. Preserve the
[Nasdaq source notice](../mac/SI/Core/Resources/English/Nasdaq-NOTICE.txt)
with distributed resources.
