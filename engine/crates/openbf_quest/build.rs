// The audio backend (cpal -> oboe) is C++: link the NDK's shared C++ runtime
// (quest/build_apk.sh copies libc++_shared.so into the APK).
fn main() {
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("android") {
        println!("cargo:rustc-link-lib=dylib=c++_shared");
    }
}
