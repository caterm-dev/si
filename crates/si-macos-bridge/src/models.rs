//! Shared model availability; disk I/O and inference never hold the state lock.

use std::path::Path;
use std::sync::{Arc, Mutex};

use si_engine::SmallReranker;

#[derive(Default)]
struct State {
    requested: Option<u8>,
    revision: u64,
    models: [Option<Arc<SmallReranker>>; 2],
}

#[derive(Default)]
pub(super) struct Models(Mutex<State>);

impl Models {
    /// In-memory selection only. The worker releases old weights, including when disabled.
    pub fn select(&self, model: u8) -> u64 {
        if model > 2 {
            return 0;
        }
        let mut state = self.0.lock().unwrap();
        if state.requested == Some(model) {
            return 0;
        }
        state.requested = Some(model);
        state.revision = state.revision.wrapping_add(1).max(1);
        state.revision
    }

    /// Run on the loading worker. Superseded queued jobs do no I/O.
    pub fn load_selected(&self, directory: Option<&Path>, model: u8, revision: u64) -> bool {
        let previous = {
            let mut state = self.0.lock().unwrap();
            if state.requested != Some(model) || state.revision != revision {
                return false;
            }
            std::mem::take(&mut state.models)
        };
        drop(previous);
        if model == 0 {
            return true;
        }
        let Some(directory) = directory else {
            return false;
        };
        let Ok(model_weights) = SmallReranker::open(directory) else {
            return false;
        };
        let mut state = self.0.lock().unwrap();
        if state.requested != Some(model) || state.revision != revision {
            return false;
        }
        state.models[usize::from(model - 1)] = Some(Arc::new(model_weights));
        true
    }

    /// Explicit synchronous fixture/tool loading, before publishing an engine.
    pub fn load(&self, directory: &Path, model: u8) -> bool {
        if !(1..=2).contains(&model) {
            return false;
        }
        let Ok(weights) = SmallReranker::open(directory) else {
            return false;
        };
        self.0.lock().unwrap().models[usize::from(model - 1)] = Some(Arc::new(weights));
        true
    }

    /// Retain a scorer for the entire conversion, independent of later switches/unloads.
    pub fn snapshot(&self, model: u8) -> Option<Arc<SmallReranker>> {
        if !(1..=2).contains(&model) {
            return None;
        }
        let state = self.0.lock().unwrap();
        if state.requested.is_some_and(|requested| requested != model) {
            return None;
        }
        state.models[usize::from(model - 1)].clone()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn repeated_selection_coalesces_and_obsolete_work_cannot_load() {
        let models = Models::default();
        let small = models.select(1);
        assert_ne!(small, 0);
        assert_eq!(models.select(1), 0);
        let large = models.select(2);
        assert_ne!(large, small);
        assert!(!models.load_selected(None, 1, small));
        let disabled = models.select(0);
        assert!(!models.load_selected(None, 2, large));
        assert!(models.load_selected(None, 0, disabled));
        assert!(models.snapshot(1).is_none());
        assert!(models.snapshot(2).is_none());
        assert_eq!(models.select(0), 0);
    }

    #[test]
    fn failed_load_stays_statistical_until_selection_changes() {
        let models = Models::default();
        let revision = models.select(1);
        assert!(!models.load_selected(None, 1, revision));
        assert!(models.snapshot(1).is_none());
        assert_eq!(models.select(1), 0);
        assert_eq!(models.select(255), 0);
        assert!(models.snapshot(255).is_none());
        models.select(0);
        assert_ne!(models.select(1), revision);
    }
}
