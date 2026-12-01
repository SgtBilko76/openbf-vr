//! Meta Quest entry point (`game/src/main.rs` includes it on Android; the
//! `openbf_quest` cdylib builds that file as its library root).
//!
//! The Quest has no command line or terminal: this cdylib is the APK's
//! NativeActivity library. `android_main` sets up the data folder, routes
//! stdout/stderr to logcat and a log file, and runs `game`'s own `main`
//! (src/main.rs, compiled here as a module) with the launch arguments.

mod quest {
    use std::ffi::CString;
    use std::io::{BufRead, BufReader, Write};
    use std::os::fd::FromRawFd;
    use std::path::{Path, PathBuf};
    use winit::platform::android::activity::AndroidApp;

    #[link(name = "log")]
    extern "C" {
        fn __android_log_write(prio: i32, tag: *const std::ffi::c_char, text: *const std::ffi::c_char) -> i32;
    }

    fn logcat(prio: i32, line: &str) {
        let tag = c"openbf";
        if let Ok(text) = CString::new(line.replace('\0', " ")) {
            unsafe { __android_log_write(prio, tag.as_ptr(), text.as_ptr()) };
        }
    }

    /// stdout and stderr into logcat (tag `openbf`) and `<data>/openbf_data/logs/quest.log`.
    fn redirect_output(log_file: &Path) {
        let mut fds = [0; 2];
        if unsafe { libc::pipe(fds.as_mut_ptr()) } != 0 {
            return;
        }
        unsafe {
            libc::dup2(fds[1], 1);
            libc::dup2(fds[1], 2);
            libc::close(fds[1]);
        }
        let mut file = std::fs::File::create(log_file).ok();
        let read = unsafe { std::fs::File::from_raw_fd(fds[0]) };
        std::thread::Builder::new()
            .name("openbf-log".into())
            .spawn(move || {
                for line in BufReader::new(read).lines().map_while(Result::ok) {
                    logcat(4, &line);
                    if let Some(f) = file.as_mut() {
                        let _ = writeln!(f, "{line}");
                        let _ = f.flush();
                    }
                }
            })
            .ok();
    }

    /// The game's folder: `assets_baked/`, `missions/` and `openbf_data/`
    /// (adb push target). `/sdcard/Android/data/<package>/files`.
    fn data_root(app: &AndroidApp) -> PathBuf {
        app.external_data_path()
            .unwrap_or_else(|| PathBuf::from("/sdcard/Android/data/com.bilko.openbfvr/files"))
    }

    pub fn run(android: AndroidApp) {
        let root = data_root(&android);
        let data = root.join("openbf_data");
        let _ = std::fs::create_dir_all(data.join("logs"));
        redirect_output(&data.join("logs").join("quest.log"));
        std::panic::set_hook(Box::new(|info| {
            let bt = std::backtrace::Backtrace::force_capture();
            logcat(6, &format!("panic: {info}\n{bt}"));
            eprintln!("panic: {info}\n{bt}");
        }));
        // Engines read HOME and relative data paths (`assets_baked`, `missions`).
        let _ = std::env::set_current_dir(&root);
        unsafe {
            std::env::set_var("HOME", &root);
            std::env::set_var("OPENBF_DATA_DIR", &data);
        }
        // Launch arguments: <root>/openbf_args.txt, else the shell in VR.
        let args = std::fs::read_to_string(root.join("openbf_args.txt"))
            .ok()
            .map(|s| s.lines().filter(|l| !l.trim_start().starts_with('#')).collect::<Vec<_>>().join(" "))
            .filter(|s| !s.trim().is_empty())
            .unwrap_or_else(|| "--vr".to_string());
        if std::env::var_os("OPENBF_ARGS").is_none() {
            unsafe { std::env::set_var("OPENBF_ARGS", &args) };
        }
        println!("openbf quest: root {} args [{args}]", root.display());
        game::android::set_app(android);
        match crate::main() {
            Ok(()) => println!("openbf quest: game returned"),
            Err(e) => {
                eprintln!("openbf quest: error: {e:#}");
                logcat(6, &format!("error: {e:#}"));
            }
        }
        // Let the log thread drain, then leave the process without running
        // C++ static destructors: oboe's audio threads are still alive, and
        // exit() aborted on their destroyed mutexes ("FORTIFY ... destroyed mutex").
        std::thread::sleep(std::time::Duration::from_millis(300));
        unsafe { libc::_exit(0) };
    }
}

#[no_mangle]
fn android_main(app: winit::platform::android::activity::AndroidApp) {
    quest::run(app);
}
