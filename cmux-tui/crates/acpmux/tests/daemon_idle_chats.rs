//! An idle acpmux daemon WITH CHATS must not wake up (cmux-ad m9, 2026-11-04): on
//! Lawrence's Mac, with no user action, every cmux build's acpmux daemon used 18-52 %
//! CPU, and every one of them had chats whose turns had ended. `daemon_idle.rs`
//! covers a daemon with no agent and no session; this one has what a person's daemon
//! has: its own store on disk (not `--memory`), a fake agent harness, CHATS chats each
//! answered once, each attached by a client the way the app keeps an open chat, the
//! app's watch streams, and a short idle-child time so the harnesses hibernate as they
//! do after 2 minutes. It then counts CPU time and context switches of the daemon and
//! of every process it started (the router, agent hosts, harnesses) over quiet
//! windows. A process that runs in every window wakes on a loop. On macOS a failure
//! names the loop: `sample` of the busiest process, the top of its call graph.
#![cfg(unix)]
// PROBE 3, never merges: what probe 2 used and this one does not stays in the file.
#![allow(dead_code)]

#[path = "support/daemon_env.rs"]
mod daemon_env;
// The daemon this test starts runs tests/fake_agent.py only.
const HERMETIC: daemon_env::Process = daemon_env::Process::deny();

use serde_json::{Value, json};
use std::collections::BTreeSet;
use std::fs;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::process::{Child, Stdio};
use std::time::Duration;

/// Chats made, each answered once.
const CHATS: usize = 3;
/// How long an unused harness lives here (the daemon's default is 120 s).
const IDLE_CHILD_SECS: &str = "3";
/// After the last turn: the harnesses hibernate, one-shot work (saves, the chat scan) ends.
const SETTLE: Duration = Duration::from_secs(15);
/// Quiet window over which wakeups are counted, and how many (the median is judged).
const WINDOW: Duration = Duration::from_secs(2);
const WINDOWS: usize = 50;
/// PROBE 3: a 2 s window with this many daemon switches or more holds a wake.
const WAKE_SWITCHES: u64 = 4;
/// Context switches allowed per process in its median window: a 1 Hz wake gives 10.
const MAX_SWITCHES_PER_WINDOW: u64 = 5;
/// CPU allowed per process in its median window: 0.5 % of one core.
const MAX_CPU_PER_WINDOW: Duration = Duration::from_millis(50);

const ATTACH_KINDS: &[&str] = &[
    "transcript",
    "available_commands_update",
    "usage_update",
    "config_option_update",
    "bookmarks",
    "queue_order",
    "queue_updated",
    "prompt_refused",
];

struct Rpc {
    reader: BufReader<UnixStream>,
    writer: UnixStream,
    next: u64,
}

impl Rpc {
    fn connect(path: &Path) -> Self {
        let s = UnixStream::connect(path).expect("connect to the daemon socket");
        s.set_read_timeout(Some(Duration::from_secs(60))).unwrap();
        Self { reader: BufReader::new(s.try_clone().unwrap()), writer: s, next: 0 }
    }

    fn call(&mut self, method: &str, params: Value) -> Value {
        self.next += 1;
        let line = json!({"jsonrpc": "2.0", "id": self.next, "method": method, "params": params});
        self.writer.write_all(format!("{line}\n").as_bytes()).unwrap();
        loop {
            let mut text = String::new();
            assert!(self.reader.read_line(&mut text).unwrap() > 0, "the daemon closed the socket");
            let Ok(v) = serde_json::from_str::<Value>(&text) else { continue };
            if v.get("id") == Some(&json!(self.next)) {
                assert!(v.get("error").is_none(), "{method} failed: {v}");
                return v["result"].clone();
            }
        }
    }

    /// Keeps the connection open and reads (and drops) what the daemon pushes, as the app does.
    fn drain(self) -> std::thread::JoinHandle<()> {
        let mut reader = self.reader;
        let writer = self.writer;
        std::thread::spawn(move || {
            let _keep = writer;
            let _ = reader.get_ref().set_read_timeout(None);
            let mut line = String::new();
            while reader.read_line(&mut line).map(|n| n > 0).unwrap_or(false) {
                line.clear();
            }
        })
    }
}

#[derive(Clone, Copy, Debug, Default)]
struct Usage {
    cpu: Duration,
    switches: u64,
}

#[cfg(target_os = "macos")]
fn usage(pid: u32) -> Option<Usage> {
    use std::os::raw::{c_int, c_void};
    #[repr(C)]
    #[derive(Default)]
    struct TaskInfo {
        virtual_size: u64,
        resident_size: u64,
        total_user: u64,
        total_system: u64,
        threads_user: u64,
        threads_system: u64,
        policy: i32,
        faults: i32,
        pageins: i32,
        cow_faults: i32,
        messages_sent: i32,
        messages_received: i32,
        syscalls_mach: i32,
        syscalls_unix: i32,
        csw: i32,
        threadnum: i32,
        numrunning: i32,
        priority: i32,
    }
    #[repr(C)]
    #[derive(Default)]
    struct Timebase {
        numer: u32,
        denom: u32,
    }
    unsafe extern "C" {
        fn proc_pidinfo(
            pid: c_int,
            flavor: c_int,
            arg: u64,
            buffer: *mut c_void,
            size: c_int,
        ) -> c_int;
        fn mach_timebase_info(info: *mut Timebase) -> c_int;
    }
    const PROC_PIDTASKINFO: c_int = 4;
    let mut task = TaskInfo::default();
    let mut timebase = Timebase::default();
    // SAFETY: the buffer matches the flavor's C layout and size.
    let got = unsafe {
        let size = size_of::<TaskInfo>() as c_int;
        mach_timebase_info(&raw mut timebase);
        proc_pidinfo(pid as c_int, PROC_PIDTASKINFO, 0, (&raw mut task).cast(), size) == size
    };
    if !got {
        return None;
    }
    let ticks = task.total_user + task.total_system;
    let nanos = ticks as u128 * timebase.numer as u128 / timebase.denom.max(1) as u128;
    Some(Usage { cpu: Duration::from_nanos(nanos as u64), switches: task.csw.max(0) as u64 })
}

#[cfg(target_os = "linux")]
fn usage(pid: u32) -> Option<Usage> {
    let stat = fs::read_to_string(format!("/proc/{pid}/stat")).ok()?;
    let fields: Vec<&str> = stat[stat.rfind(')')? + 2..].split(' ').collect();
    let ticks: u64 = fields[11].parse::<u64>().ok()? + fields[12].parse::<u64>().ok()?;
    // SAFETY: sysconf has no preconditions.
    let hz = unsafe { libc::sysconf(libc::_SC_CLK_TCK) }.max(1) as u64;
    let switches = fs::read_dir(format!("/proc/{pid}/task"))
        .ok()?
        .filter_map(Result::ok)
        .filter_map(|task| fs::read_to_string(task.path().join("status")).ok())
        .flat_map(|status| {
            status
                .lines()
                .filter(|line| line.contains("ctxt_switches:"))
                .filter_map(|line| line.split_whitespace().nth(1)?.parse::<u64>().ok())
                .collect::<Vec<_>>()
        })
        .sum();
    Some(Usage { cpu: Duration::from_millis(ticks * 1000 / hz), switches })
}

/// Each thread of `pid` as (thread handle, name, CPU time): macOS `PROC_PIDLISTTHREADS` and
/// `PROC_PIDTHREADINFO`. A thread whose time grew in a window ran in it; a handle that is new in
/// every window is a thread made and ended per wake (a blocking pool thread past its keep-alive).
#[cfg(target_os = "macos")]
fn threads(pid: u32) -> Vec<(u64, String, Duration)> {
    use std::os::raw::{c_int, c_void};
    #[repr(C)]
    struct ThreadInfo {
        user_time: u64,
        system_time: u64,
        cpu_usage: i32,
        policy: i32,
        run_state: i32,
        flags: i32,
        sleep_time: i32,
        curpri: i32,
        priority: i32,
        maxpriority: i32,
        name: [u8; 64],
    }
    unsafe extern "C" {
        fn proc_pidinfo(
            pid: c_int,
            flavor: c_int,
            arg: u64,
            buffer: *mut c_void,
            size: c_int,
        ) -> c_int;
    }
    const PROC_PIDTHREADINFO: c_int = 5;
    const PROC_PIDLISTTHREADS: c_int = 6;
    let mut handles = vec![0u64; 512];
    // SAFETY: the buffer holds `handles.len()` u64 handles, as the flavor writes.
    let got = unsafe {
        proc_pidinfo(
            pid as c_int,
            PROC_PIDLISTTHREADS,
            0,
            handles.as_mut_ptr().cast(),
            (handles.len() * 8) as c_int,
        )
    };
    handles.truncate(usize::try_from(got.max(0)).unwrap_or(0) / 8);
    handles
        .into_iter()
        .filter_map(|handle| {
            let mut info: ThreadInfo = unsafe { std::mem::zeroed() };
            let size = size_of::<ThreadInfo>() as c_int;
            // SAFETY: `info` matches struct proc_threadinfo and its size.
            let read = unsafe {
                proc_pidinfo(pid as c_int, PROC_PIDTHREADINFO, handle, (&raw mut info).cast(), size)
            };
            (read == size).then(|| {
                let end = info.name.iter().position(|b| *b == 0).unwrap_or(info.name.len());
                let name = String::from_utf8_lossy(&info.name[..end]).into_owned();
                (handle, name, Duration::from_nanos(info.user_time + info.system_time))
            })
        })
        .collect()
}

#[cfg(not(target_os = "macos"))]
fn threads(_pid: u32) -> Vec<(u64, String, Duration)> {
    Vec::new()
}

/// The daemon threads that ran in EVERY window, and whether a new thread was made in every window:
/// either is a periodic wake, however cheap each wake is (a 10 s timer passes a 5-switch budget).
fn every_window(marks: &[Vec<(u64, String, Duration)>]) -> Vec<String> {
    let windows: Vec<(Vec<u64>, bool)> = marks
        .windows(2)
        .map(|pair| {
            let before: std::collections::HashMap<u64, Duration> =
                pair[0].iter().map(|(h, _, t)| (*h, *t)).collect();
            let ran = pair[1]
                .iter()
                .filter(|(h, _, t)| before.get(h).is_some_and(|was| t > was))
                .map(|(h, _, _)| *h)
                .collect();
            let made = pair[1].iter().any(|(h, _, _)| !before.contains_key(h));
            (ran, made)
        })
        .collect();
    if windows.is_empty() {
        return Vec::new();
    }
    let mut found: Vec<String> = marks[marks.len() - 1]
        .iter()
        .filter(|(h, _, _)| windows.iter().all(|(ran, _)| ran.contains(h)))
        .map(|(h, name, _)| format!("thread {name}#{h:x} ran in every window"))
        .collect();
    if windows.iter().all(|(_, made)| *made) {
        found.push("a new thread was made in every window".to_owned());
    }
    found
}

/// The threads of `pid` that ran in each window: name, handle, CPU, and whether the thread was
/// new in that window.
fn thread_report(marks: &[Vec<(u64, String, Duration)>]) -> String {
    let mut lines = Vec::new();
    for (n, pair) in marks.windows(2).enumerate() {
        let before: std::collections::HashMap<u64, Duration> =
            pair[0].iter().map(|(h, _, t)| (*h, *t)).collect();
        let mut ran = Vec::new();
        for (handle, name, time) in &pair[1] {
            match before.get(handle) {
                Some(was) if time > was => {
                    ran.push(format!("{name}#{handle:x} +{:?}", *time - *was))
                }
                Some(_) => {}
                None => ran.push(format!("NEW {name}#{handle:x} {time:?}")),
            }
        }
        let gone =
            pair[0].iter().filter(|(h, _, _)| !pair[1].iter().any(|(k, _, _)| k == h)).count();
        lines.push(format!("  window {}: ran [{}], ended threads {gone}", n + 1, ran.join(", ")));
    }
    lines.join("\n")
}

/// (pid, ppid, command) of every process.
fn table() -> Vec<(u32, u32, String)> {
    let out = std::process::Command::new("ps")
        .args(["-A", "-ww", "-o", "pid=,ppid=,command="])
        .output()
        .unwrap();
    String::from_utf8_lossy(&out.stdout)
        .lines()
        .filter_map(|line| {
            let mut fields = line.split_whitespace();
            let pid = fields.next()?.parse().ok()?;
            let ppid = fields.next()?.parse().ok()?;
            Some((pid, ppid, fields.collect::<Vec<_>>().join(" ")))
        })
        .collect()
}

/// Whether `pid`'s environment names `needle` (this user's processes only).
fn environment_has(pid: u32, needle: &str) -> bool {
    #[cfg(target_os = "linux")]
    {
        fs::read(format!("/proc/{pid}/environ"))
            .is_ok_and(|env| String::from_utf8_lossy(&env).contains(needle))
    }
    #[cfg(target_os = "macos")]
    {
        std::process::Command::new("ps")
            .args(["-E", "-ww", "-o", "command=", "-p", &pid.to_string()])
            .output()
            .is_ok_and(|out| String::from_utf8_lossy(&out.stdout).contains(needle))
    }
}

/// The daemon and every process it started, also those that left its tree (agent hosts
/// outlive their daemon): their environment names this test's home.
fn processes(daemon: u32, home: &Path) -> Vec<(u32, String)> {
    let rows = table();
    let mut ours: BTreeSet<u32> = BTreeSet::from([daemon]);
    loop {
        let before = ours.len();
        for (pid, ppid, _) in &rows {
            if ours.contains(ppid) {
                ours.insert(*pid);
            }
        }
        if ours.len() == before {
            break;
        }
    }
    let needle = home.to_string_lossy().into_owned();
    for (pid, _, command) in &rows {
        if !ours.contains(pid)
            && (command.contains("acpmux") || command.contains("fake_agent"))
            && environment_has(*pid, &needle)
        {
            ours.insert(*pid);
        }
    }
    rows.into_iter()
        .filter(|(pid, _, _)| ours.contains(pid))
        .map(|(pid, _, command)| {
            let name = if pid == daemon {
                "daemon".to_owned()
            } else {
                command.chars().take(120).collect()
            };
            (pid, name)
        })
        .collect()
}

/// The top of `sample`'s call graph for `pid` (macOS), else nothing.
fn sample_of(pid: u32, scratch: &Path) -> String {
    #[cfg(target_os = "macos")]
    {
        let file = scratch.join(format!("sample-{pid}.txt"));
        let _ = std::process::Command::new("/usr/bin/sample")
            .args([&pid.to_string(), "3", "-mayDie", "-file"])
            .arg(&file)
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status();
        let text = fs::read_to_string(&file).unwrap_or_default();
        let graph = text.split("Call graph:").nth(1).unwrap_or("");
        let tops = text.split("Sort by top of stack").nth(1).unwrap_or("");
        let graph: Vec<&str> = graph.lines().take(70).collect();
        let tops: Vec<&str> = tops.lines().take(16).collect();
        format!(
            "sample {pid} (call graph):\n{}\ntop of stack:\n{}",
            graph.join("\n"),
            tops.join("\n")
        )
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = (pid, scratch);
        String::new()
    }
}

fn private_dir(path: &Path) {
    use std::os::unix::fs::PermissionsExt;
    fs::create_dir_all(path).unwrap();
    fs::set_permissions(path, fs::Permissions::from_mode(0o700)).unwrap();
}

struct Daemon(Child);

impl Drop for Daemon {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

/// PROBE: the daemon's log lines, each with the time the test read it.
type Log = std::sync::Arc<std::sync::Mutex<Vec<(std::time::Instant, String)>>>;

fn start(
    scratch: &Path,
    home: &Path,
    checkpoint_ms: Option<&str>,
) -> (Daemon, PathBuf, Log, std::time::Instant) {
    let socket = scratch.join("s.sock");
    let mut command = daemon_env::command(scratch, daemon_env::Agents::StandIn, &[]);
    if let Some(ms) = checkpoint_ms {
        command.env("ACPMUX_TEST_JOURNAL_CHECKPOINT_MS", ms);
    }
    let born = std::time::Instant::now();
    let mut child = command
        .args(["daemon", "run", "--ready-fd", "1", "--log", "trace"])
        .env("ACPMUX_HOME", home)
        .env("ACPMUX_SOCKET", &socket)
        .env("ACPMUX_IDLE_CHILD_SECS", IDLE_CHILD_SECS)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .unwrap();
    let stdout = child.stdout.take().unwrap();
    let mut lines = BufReader::new(stdout).lines().map_while(Result::ok);
    let ready = lines
        .by_ref()
        .any(|line| serde_json::from_str::<Value>(&line).is_ok_and(|v| v["ready"] == true));
    if !ready {
        let _ = child.kill();
        panic!("the daemon exited without a readiness line: {:?}", child.wait());
    }
    let log = Log::default();
    let keep = log.clone();
    std::thread::spawn(move || {
        for line in lines {
            keep.lock().unwrap().push((std::time::Instant::now(), line));
        }
    });
    (Daemon(child), socket, log, born)
}

/// PROBE 3: `sample` of `pid` at 1 ms for 6 s (macOS): the call graph and the top of stack.
fn sample_6s(pid: u32, scratch: &Path) -> String {
    #[cfg(target_os = "macos")]
    {
        let file = scratch.join(format!("sample3-{pid}.txt"));
        let status = std::process::Command::new("/usr/bin/sample")
            .args([&pid.to_string(), "6", "1", "-mayDie", "-file"])
            .arg(&file)
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status();
        let text = fs::read_to_string(&file).unwrap_or_default();
        let after = text.split("Call graph:").nth(1).unwrap_or("");
        let graph = after.split("Total number in stack").next().unwrap_or("");
        let tops = after.split("Sort by top of stack").nth(1).unwrap_or("");
        let tops = tops.split("Binary Images:").next().unwrap_or("");
        let cut = |line: &str| line.chars().take(200).collect::<String>();
        let graph: Vec<String> = graph.lines().take(600).map(cut).collect();
        let tops: Vec<String> = tops.lines().take(40).map(cut).collect();
        format!(
            "sample status {status:?}, {} bytes\ncall graph:\n{}\ntop of stack:\n{}",
            text.len(),
            graph.join("\n"),
            tops.join("\n")
        )
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = (pid, scratch);
        "no sample on this OS".to_owned()
    }
}

#[test]
fn acpmux_daemon_with_finished_chats_has_no_periodic_wakeups() {
    probe("chats", None, CHATS);
}

/// PROBE: the journal checkpoint comes 1 s after a change, so it is over before the windows.
#[test]
fn acpmux_daemon_with_finished_chats_has_no_periodic_wakeups_with_an_early_checkpoint() {
    probe("early-checkpoint", Some("1000"), CHATS);
}

/// PROBE 3: the daemon with the app's two watch streams and NO chat, the same windows.
#[test]
fn acpmux_daemon_with_finished_chats_has_no_periodic_wakeups_with_no_chat() {
    probe("no-chat", None, 0);
}

/// PROBE 3: windows of 2 s for 100 s that start when the last chat's turn ended (no settle time
/// apart), each line with the time since the daemon's start and since the chats' end. After 60 s
/// the wakes of 20 s to 60 s predict the next one (30 s later), and `sample` runs on the daemon
/// for 6 s from 2 s before it.
fn probe(arm: &str, checkpoint_ms: Option<&str>, chats: usize) {
    use std::time::Instant;
    let scratch = std::env::temp_dir().join(format!(
        "amx-idlechat-{}-{}",
        std::process::id(),
        uuid::Uuid::now_v7().simple()
    ));
    let home = scratch.join("acpmux");
    private_dir(&home);
    let work = scratch.join("work");
    fs::create_dir_all(&work).unwrap();
    let config = json!({
        "harnesses": {"fake": {
            "argv": ["python3", concat!(env!("CARGO_MANIFEST_DIR"), "/tests/fake_agent.py")]
        }},
        "defaultHarness": "fake", "permissionPolicy": "approve-all"
    });
    fs::write(home.join("config.json"), config.to_string()).unwrap();
    let (daemon, socket, log, born) = start(&scratch, &home, checkpoint_ms);
    let pid = daemon.0.id();

    // The app's own connection: the session watch and the chat list watch.
    let mut app = Rpc::connect(&socket);
    app.call("initialize", json!({"protocolVersion": 1}));
    app.call("_acpmux/watch", json!({"enabled": true}));
    app.call("_acpmux/chats_watch", json!({"enabled": true}));
    let mut streams = vec![app.drain()];
    // Each chat: made, answered once, then attached as an open chat on screen.
    for i in 0..chats {
        let mut rpc = Rpc::connect(&socket);
        rpc.call("initialize", json!({"protocolVersion": 1}));
        let made = rpc.call("session/new", json!({"cwd": work, "mcpServers": []}));
        let id = made["sessionId"].as_str().expect("session/new gave no sessionId").to_owned();
        let ended = rpc.call(
            "session/prompt",
            json!({"sessionId": id, "prompt": [{"type": "text", "text": format!("chat {i}")}]}),
        );
        assert!(ended.get("stopReason").is_some(), "the turn did not end: {ended}");
        rpc.call(
            "_acpmux/attach",
            json!({"sessionId": id, "limit": 400, "maxBytes": 128 * 1024,
                   "kinds": ATTACH_KINDS, "eventStream": true, "visible": i == 0}),
        );
        streams.push(rpc.drain());
    }
    let chats_end = Instant::now();
    let procs = processes(pid, &home);
    let me = procs.iter().position(|(p, _)| *p == pid).expect("the daemon is in the table");
    println!(
        "PROBE3 {arm}: checkpoint_ms {checkpoint_ms:?}, {chats} chats, daemon pid {pid}, {} \
         processes; windows start daemon+{:.1}s chats+{:.1}s",
        procs.len(),
        born.elapsed().as_secs_f64(),
        chats_end.elapsed().as_secs_f64()
    );
    let first = Instant::now();
    let mut edges = vec![first];
    let mut marks = vec![procs.iter().map(|(p, _)| usage(*p)).collect::<Vec<_>>()];
    let mut daemon_threads = vec![threads(pid)];
    let mut wakes: Vec<Duration> = Vec::new();
    let mut sampler: Option<(Duration, std::thread::JoinHandle<String>)> = None;
    for n in 0..WINDOWS {
        let due = first + WINDOW * u32::try_from(n + 1).unwrap();
        std::thread::sleep(due.saturating_duration_since(Instant::now()));
        marks.push(procs.iter().map(|(p, _)| usage(*p)).collect());
        daemon_threads.push(threads(pid));
        edges.push(Instant::now());
        let (cpu, switches) = match (marks[n][me], marks[n + 1][me]) {
            (Some(a), Some(b)) => {
                (b.cpu.saturating_sub(a.cpu), b.switches.saturating_sub(a.switches))
            }
            _ => (Duration::ZERO, u64::MAX),
        };
        let before: std::collections::HashMap<u64, Duration> =
            daemon_threads[n].iter().map(|(h, _, t)| (*h, *t)).collect();
        let mut ran = Vec::new();
        for (handle, name, time) in &daemon_threads[n + 1] {
            match before.get(handle) {
                Some(was) if time > was => {
                    ran.push(format!("{name}#{handle:x} +{:?}", *time - *was))
                }
                Some(_) => {}
                None => ran.push(format!("NEW {name}#{handle:x} {time:?}")),
            }
        }
        let gone = daemon_threads[n]
            .iter()
            .filter(|(h, _, _)| !daemon_threads[n + 1].iter().any(|(k, _, _)| k == h))
            .count();
        let from = edges[n] - first;
        let sampled = sampler
            .as_ref()
            .is_some_and(|(at, _)| from + WINDOW > *at && from < *at + Duration::from_secs(9));
        println!(
            "PROBE3 {arm} w{:02} from win+{:.1}s daemon+{:.1}s chats+{:.1}s: sw={switches} \
             cpu={cpu:?}{} threads={} ran=[{}] ended={gone}",
            n + 1,
            from.as_secs_f64(),
            (edges[n] - born).as_secs_f64(),
            (edges[n] - chats_end).as_secs_f64(),
            if sampled { " SAMPLE-RUNS" } else { "" },
            daemon_threads[n + 1].len(),
            ran.join(", ")
        );
        if switches >= WAKE_SWITCHES && switches != u64::MAX {
            wakes.push(from);
        }
        if n + 1 == 30 {
            // The wakes of 20 s to 60 s, each 30 s later; the first that leaves time to start.
            let predicted = wakes
                .iter()
                .filter(|at| **at >= Duration::from_secs(20))
                .map(|at| *at + Duration::from_secs(30))
                .find(|at| *at >= Duration::from_secs(64) && *at <= Duration::from_secs(90));
            let at = predicted.map_or(Duration::from_secs(66), |p| p - Duration::from_secs(2));
            println!(
                "PROBE3 {arm} sample plan: wake windows so far (win+s) {:?}; predicted wake \
                 {predicted:?}; sample of pid {pid} for 6 s at 1 ms from win+{:.1}s",
                wakes.iter().map(Duration::as_secs_f64).collect::<Vec<_>>(),
                at.as_secs_f64()
            );
            let (start, dir) = (first + at, scratch.clone());
            sampler = Some((
                at,
                std::thread::spawn(move || {
                    std::thread::sleep(start.saturating_duration_since(Instant::now()));
                    sample_6s(pid, &dir)
                }),
            ));
        }
    }
    for (at, (p, name)) in procs.iter().enumerate() {
        let windows: Vec<String> = marks
            .windows(2)
            .map(|pair| match (pair[0][at], pair[1][at]) {
                (Some(a), Some(b)) => b.switches.saturating_sub(a.switches).to_string(),
                _ => "gone".to_owned(),
            })
            .collect();
        println!("PROBE3 {arm} process {name} (pid {p}) switches: {}", windows.join(" "));
    }
    {
        let log = log.lock().unwrap();
        let after: Vec<_> = log.iter().filter(|(at, _)| *at >= chats_end).collect();
        println!(
            "PROBE3 {arm} log lines: {} in all, {} after the chats' end",
            log.len(),
            after.len()
        );
        for (at, line) in after.iter().take(80) {
            println!(
                "PROBE3 {arm} log daemon+{:.3}s chats+{:.3}s win+{:.3}s: {}",
                (*at - born).as_secs_f64(),
                (*at - chats_end).as_secs_f64(),
                at.saturating_duration_since(first).as_secs_f64(),
                line.chars().take(300).collect::<String>()
            );
        }
    }
    if let Some((at, handle)) = sampler {
        let text = handle.join().unwrap_or_else(|_| "the sample thread panicked".to_owned());
        println!("PROBE3 {arm} sample from win+{:.1}s:\n{text}", at.as_secs_f64());
    }
    drop(streams);
    drop(daemon);
    let _ = fs::remove_dir_all(&scratch);
    panic!("PROBE 3, never merges: arm {arm} ended; read the PROBE3 lines above");
}
