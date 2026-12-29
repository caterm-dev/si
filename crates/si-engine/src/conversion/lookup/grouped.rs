use super::{Language, Lexeme, Lookup};
use crate::conversion::ConversionWork;

impl<'a> Lookup<'a> {
    /// Walk existing sorted dictionary ranges; never enumerate 2^n spellings.
    /// Request-local traversal is bounded independently of input ambiguity.
    pub(in crate::conversion) fn visit_grouped(
        &self,
        language: Language,
        masks: &[u32],
        work: Option<&ConversionWork>,
        mut emit: impl FnMut(Lexeme<'a>, &str),
    ) {
        let (rows, mut query) = self.query(language);
        let mut pending = vec![(rows, String::new())];
        let mut visited = 0;
        let mut emitted = 0;
        while let Some((rows, spelling)) = pending.pop() {
            visited += 1;
            if visited > 4096 || emitted >= 256 || work.is_some_and(ConversionWork::is_cancelled) {
                break;
            }
            let depth = spelling.len();
            if depth > 0 {
                let (terminals, _) = rows.terminals(depth);
                // Bound dense homophones by lexical count, with stable byte ties.
                let mut words: Vec<_> = terminals.iter().collect();
                words.sort_by(|a, b| {
                    b.word
                        .count()
                        .cmp(&a.word.count())
                        .then_with(|| a.word.text.as_bytes().cmp(b.word.text.as_bytes()))
                });
                for row in words.into_iter().take(32) {
                    emit(self.word(row.word), &spelling);
                    emitted += 1;
                    if emitted >= 256 {
                        break;
                    }
                }
            }
            let Some(&mask) = masks.get(depth) else {
                continue;
            };
            // Reverse push order makes the traversal itself lexicographic.
            for letter in (b'a'..=b'z').rev() {
                if mask & (1 << (letter - b'a')) == 0 {
                    continue;
                }
                let next = query.matching(rows, depth, letter);
                if !next.is_empty() {
                    let mut spelling = spelling.clone();
                    spelling.push(char::from(letter));
                    pending.push((next, spelling));
                }
            }
        }
    }
}
