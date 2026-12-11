#[test]
#[ignore = "scheduler benchmark; run alone in release mode with --nocapture"]
fn benchmark_submit_capacity_with_real_commands() {
    use std::hint::black_box;
    use std::time::Instant;
    for (batch, rounds) in [(1usize, 2000usize), (64, 2000), (4095, 300)] {
        let scheduler = Scheduler {
            lanes: Mutex::new(test_lanes(32 << 20)),
            work: Condvar::new(),
            finished: Condvar::new(),
            workers_started: AtomicUsize::new(1),
        };
        scheduler.lock().lanes.insert(1, Lane::new(0, 4160));
        let mut growth = 0usize;
        let mut submit_ns = Vec::with_capacity(rounds);
        let mut held_ns = Vec::with_capacity(rounds);
        let mut retained = 0;
        for round in 0..rounds + 10 {
            for n in 0..batch {
                let mut lanes = scheduler.lock();
                let lane = lanes.lanes.get_mut(&1).unwrap();
                let capacity = lane.unsubmitted.capacity();
                let mut request = test_req(64 << 10, 0);
                request.tag = black_box((round * batch + n) as u64);
                lane.unsubmitted.push(Command::Read(QueuedRequest::new(request), None));
                if round >= 10 && lane.unsubmitted.capacity() != capacity {
                    growth += 1;
                }
            }
            let mut lanes = scheduler.lock();
            let held = Instant::now();
            let begin = Instant::now();
            lanes.submit(1);
            let submit = begin.elapsed().as_nanos();
            let lane = &lanes.lanes[&1];
            retained = lane.unsubmitted.capacity();
            assert_eq!(lane.reads.len(), batch);
            let duration = held.elapsed().as_nanos();
            drop(lanes);
            scheduler.lock().lanes.get_mut(&1).unwrap().reads.clear();
            if round >= 10 {
                submit_ns.push(submit);
                held_ns.push(duration);
            }
        }
        submit_ns.sort_unstable();
        held_ns.sort_unstable();
        println!("submit_capacity batch={batch} rounds={rounds} command_bytes={} retained_commands={retained} retained_bytes={} vector_growth_events={growth} submit_p50_ns={} submit_p99_ns={} mutex_hold_p50_ns={} mutex_hold_p99_ns={}",
            size_of::<Command>(), retained * size_of::<Command>(), submit_ns[rounds / 2], submit_ns[rounds * 99 / 100], held_ns[rounds / 2], held_ns[rounds * 99 / 100]);
    }
}
