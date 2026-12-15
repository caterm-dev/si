# English vocabulary maintenance

Edit the flat category CSVs in [Data/English](../Data/English/). Supply an
exact output `text`, a lowercase `reading`, and a nonnegative integer
`weight`. Keep the reading explicit for names and titles with punctuation,
spaces or digits. For a domain, the reading is the full lowercase hostname,
including its dots and any hyphens or digits. Case-distinct output forms
are distinct entries. Repeating an exact text/reading pair adds its counts.

See the [wordfreq English frequency notice](../mac/SI/Resources/RankingNotices.txt).

## Common English additions

[common.csv](../Data/English/common.csv) contains SI-authored additions,
including the article `a`. Continuous spelling such as `sendaenglish`
can produce `send a english`. Its position depends on search and
shortlisting. The movie category has its own CSV.

Use the same Rust compiler and validation commands as Chinese vocabulary.
[Build and validate the lexicon](CHINESE_VOCABULARY.md) · [Candidate ranking](UNIFIED_RANKING.md)

## Stock symbols

[stocks.csv](../Data/English/stocks.csv) uses uppercase output and lowercase
readings, such as `AAPL,aapl,10`. Exclude exact text/reading pairs already in
other categories to preserve their counts. Sort unique symbols in ASCII order.
The weight of 10 is an editorial count. Conversion uses the local vocabulary.
