//! The ExecuteCommandLists calls inside a submission's existing fence groups.

#[derive(Default)]
pub(super) struct Scopes {
    named: super::FastMap<usize, bool>,
    cuts: Vec<usize>,
}

impl Scopes {
    pub(super) fn end(&mut self) {
        self.named.clear();
    }

    pub(super) fn title(
        &mut self,
        first: usize,
        named: impl IntoIterator<Item = (usize, [bool; 2]), IntoIter: Clone>,
    ) {
        let uses = named
            .into_iter()
            .map(|(copy, [before, after])| (copy, before, after));
        if crate::barriers::scope_cut(&mut self.named, uses) {
            self.cuts.push(first);
        }
    }

    pub(super) fn copyback<T>(
        &mut self,
        lists: &mut Vec<T>,
        list: T,
        sources: &[(usize, bool, bool)],
    ) {
        if crate::barriers::scope_cut(&mut self.named, sources.iter().copied()) {
            self.cuts.push(lists.len());
        }
        lists.push(list);
    }

    pub(super) fn execute<T>(&self, lists: &[T], base: usize, mut call: impl FnMut(&[T])) {
        let mut from = 0;
        for &cut in &self.cuts {
            let at = cut.saturating_sub(base).min(lists.len());
            if at > from {
                call(&lists[from..at]);
                from = at;
            }
        }
        if from < lists.len() {
            call(&lists[from..]);
        }
    }
}

pub(super) fn fence_groups<T, E>(
    lists: &[T],
    ends: &[usize],
    mut send: impl FnMut(&[T], usize, bool) -> Result<u64, E>,
) -> Result<(Vec<u64>, u64), E> {
    let mut marks = Vec::with_capacity(ends.len());
    let mut start = 0;
    for &end in ends {
        marks.push(send(&lists[start..end], start, false)?);
        start = end;
    }
    Ok((marks, send(&lists[start..], start, true)?))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[derive(Debug, PartialEq)]
    enum Event {
        Execute(Vec<&'static str>),
        Signal(u64),
    }

    fn submit(
        scopes: &Scopes,
        lists: &[&'static str],
        ends: &[usize],
    ) -> (Vec<Event>, Vec<u64>, u64) {
        let mut events = Vec::new();
        let mut fence = 40;
        let (marks, last) = fence_groups(lists, ends, |group, base, _last| {
            scopes.execute(group, base, |call| {
                events.push(Event::Execute(call.to_vec()))
            });
            fence += 1;
            events.push(Event::Signal(fence));
            Ok::<_, std::convert::Infallible>(fence)
        })
        .unwrap();
        (events, marks, last)
    }

    #[test]
    fn barriers_cut_a_shader_read_without_a_barrier_before_sync_none() {
        use Event::*;
        let mut scopes = Scopes::default();
        // Only the keys from HostList::uses; no title barrier in the first list.
        scopes.title(0, [(7, [false; 2])]);
        scopes.title(1, [(7, [true, false])]);
        assert_eq!(
            submit(&scopes, &["shader read", "from undefined"], &[]),
            (
                vec![
                    Execute(vec!["shader read"]),
                    Execute(vec!["from undefined"]),
                    Signal(41)
                ],
                vec![],
                41,
            )
        );
    }

    #[test]
    fn barriers_do_not_split_work_for_an_access_before_a_group_fence() {
        use Event::*;
        let mut scopes = Scopes::default();
        scopes.title(0, [(7, [false; 2])]);
        scopes.end();
        scopes.title(1, [(8, [false; 2])]);
        scopes.title(2, [(7, [true, false])]);
        assert_eq!(
            submit(&scopes, &["read", "unrelated", "from undefined"], &[1]),
            (
                vec![
                    Execute(vec!["read"]),
                    Signal(41),
                    Execute(vec!["unrelated", "from undefined"]),
                    Signal(42)
                ],
                vec![41],
                42,
            )
        );
    }

    #[test]
    fn barriers_cut_generated_copyback_after_discard_without_moving_fence_marks() {
        use Event::*;
        let mut lists = vec!["value write", "prelude", "discard"];
        let mut scopes = Scopes::default();
        scopes.title(1, [(7, [false, true])]);
        scopes.copyback(&mut lists, "readback", &[(7, true, true)]);
        // The late value write is marked immediately. Neither the cut before
        // the copy nor its return to UNDEFINED adds a signal of its own.
        assert_eq!(
            submit(&scopes, &lists, &[1]),
            (
                vec![
                    Execute(vec!["value write"]),
                    Signal(41),
                    Execute(vec!["prelude", "discard"]),
                    Execute(vec!["readback"]),
                    Signal(42)
                ],
                vec![41],
                42,
            )
        );
        // Synchronous, untimed: only the fence at the end of the submission.
        assert_eq!(
            submit(&scopes, &lists, &[]),
            (
                vec![
                    Execute(vec!["value write", "prelude", "discard"]),
                    Execute(vec!["readback"]),
                    Signal(41)
                ],
                vec![],
                41,
            )
        );
    }
}
