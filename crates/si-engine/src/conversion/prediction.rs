//! Tap-only continuations for committed text, independent of composition search.
use super::CandidateEngine;
use crate::{han::is_han, text_boundaries::last_fragment};

const LIMIT: usize = 12;
const MAX_CONTEXT_CHARS: usize = 256;

impl<'a> CandidateEngine<'a> {
    /// Return only the text to append. Only bundled resources are used.
    pub fn next_words(&self, preceding: &str) -> Vec<&'a str> {
        let start = preceding
            .char_indices()
            .rev()
            .nth(MAX_CONTEXT_CHARS - 1)
            .map_or(0, |(i, _)| i);
        let fragment = last_fragment(&preceding[start..]);
        let text = fragment.trim();
        let Some(last) = text.chars().next_back() else {
            return vec![];
        };
        if !is_han(last) && !last.is_ascii_alphabetic() {
            return vec![];
        }
        let Some(context) = self.context.as_ref() else {
            return vec![];
        };
        let mut top = TopWords::default();
        // Prefer the longest matching written suffix. Never complete across a
        // space or suggest the already committed portion of a dictionary word.
        if is_han(last) && !fragment.ends_with(char::is_whitespace) {
            let index = context.base_text_index();
            let mut starts = text
                .char_indices()
                .rev()
                .take_while(|&(_, c)| is_han(c))
                .take(6)
                .map(|(i, _)| i)
                .collect::<Vec<_>>();
            while let Some(i) = starts.pop() {
                for (suffix, count) in index.base_completions(&text[i..]) {
                    top.offer(suffix, count);
                }
                if !top.0.is_empty() {
                    break;
                }
            }
        }

        let normalized = text.to_ascii_lowercase();
        let history = context.base_history(&normalized, &self.scoring);
        self.scoring
            .visit_base_continuations(history, |depth, word, count| {
                // One extra preceding word favors a specific phrase over a
                // frequent bigram. Ignore corpus placeholders and sentence ends.
                top.offer(word, count as f64 * 16_f64.powi(depth as i32 - 1));
            });
        // Short conversational openings have little context and some (notably
        // "I") lack outgoing grams. Seed only the exact fragment, then fill
        // the remaining slots from the ranked evidence without duplicates.
        let starters: &[&'static str] = match normalized.as_str() {
            "我" => &["想", "要", "是", "在", "觉得"],
            "你" => &["好", "在", "是", "有没有", "觉得"],
            "你好" => &["啊", "吗", "呀", "请问"],
            "我想" => &["要", "去", "吃", "知道", "问一下"],
            "我想去" => &["看看", "吃饭", "北京", "旅游"],
            "i" => &["am", "have", "will", "think", "want"],
            "thank" => &["you"],
            _ => &[],
        };
        let (base, _) = self.scoring.lexicons();
        let mut words = Vec::with_capacity(LIMIT);
        for &word in starters {
            if base.words_for_text(word).any(|w| w.reading.is_some()) {
                words.push(word);
            }
        }
        for (word, _) in top.0 {
            if !words.contains(&word) {
                words.push(word);
            }
            if words.len() == LIMIT {
                break;
            }
        }
        words
    }
}

#[derive(Default)]
struct TopWords<'a>(Vec<(&'a str, f64)>);

impl<'a> TopWords<'a> {
    fn offer(&mut self, text: &'a str, count: f64) {
        if count <= 0.0
            || text.is_empty()
            || text.len() > 32
            || (self.0.len() == LIMIT && count < self.0[LIMIT - 1].1)
        {
            return;
        }
        let score = if text.chars().all(is_han) {
            let length = text.chars().count();
            if length > 8 {
                return;
            }
            count / (1.0 + 0.25 * (length - 1) as f64)
        } else if text.bytes().all(|c| c.is_ascii_alphabetic()) {
            count
        } else {
            return;
        };
        // Keep only the best evidence per exact insertion, with stable ties.
        let pos = self
            .0
            .partition_point(|&(other, rank)| rank > score || (rank == score && other < text));
        if pos == LIMIT {
            return;
        }
        if let Some(old) = self.0.iter().position(|&(other, _)| other == text) {
            if self.0[old].1 >= score {
                return;
            }
            self.0.remove(old);
        }
        self.0.insert(pos, (text, score));
        self.0.truncate(LIMIT);
    }
}
