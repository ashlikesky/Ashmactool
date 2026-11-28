use std::{env, path::PathBuf, process::Command};

fn main() {
    let sources = [
        "src/organizer/Controls.swift",
        "src/organizer/Organizer.swift",
        "src/panel/Wireless.swift",
        "src/panel/Performance.swift",
        "src/panel/PerformanceView.swift",
        "src/panel/StatusPanel.swift",
        "src/panel/BluetoothAccess.swift",
    ];
    for source in sources {
        println!("cargo:rerun-if-changed={source}");
    }
    println!("cargo:rerun-if-env-changed=MACOSX_DEPLOYMENT_TARGET");
    let arch = match env::var("CARGO_CFG_TARGET_ARCH").as_deref() {
        Ok("aarch64") => "arm64",
        Ok("x86_64") => "x86_64",
        _ => panic!("Unsupported macOS architecture"),
    };
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let target = format!("{arch}-apple-macosx14.0");
    let result = Command::new("xcrun")
        .args([
            "swiftc", "-swift-version", "5", "-Osize", "-parse-as-library", "-emit-library",
            "-static", "-module-name", "AshOrganizer", "-target", &target,
        ])
        .args(sources)
        .arg("-o")
        .arg(out.join("libAshOrganizer.a"))
        .status()
        .expect("run the Xcode Swift compiler");
    assert!(result.success(), "Swift menu organizer build failed");
    let swift = Command::new("xcrun")
        .args(["--find", "swiftc"])
        .output()
        .expect("locate the Xcode Swift compiler");
    assert!(swift.status.success(), "cannot locate swiftc");
    let toolchain = PathBuf::from(String::from_utf8(swift.stdout).unwrap().trim());
    let libs = toolchain.parent().unwrap().join("../lib/swift/macosx");
    println!("cargo:rustc-link-search=native={}", out.display());
    println!("cargo:rustc-link-search=native={}", libs.display());
    println!("cargo:rustc-link-search=native=/usr/lib/swift");
    println!("cargo:rustc-link-lib=static=AshOrganizer");
    println!("cargo:rustc-link-lib=framework=CoreLocation");
    println!("cargo:rustc-link-lib=framework=CoreBluetooth");
    println!("cargo:rustc-link-lib=framework=SwiftUI");
    // Rust links with -nodefaultlibs. SwiftUI availability checks still need Clang's runtime.
    let runtime = Command::new("xcrun")
        .args(["clang", "--print-file-name=libclang_rt.osx.a"])
        .output()
        .expect("locate the macOS compiler runtime");
    assert!(runtime.status.success(), "cannot locate Clang runtime");
    let archive = PathBuf::from(String::from_utf8(runtime.stdout).unwrap().trim());
    assert!(archive.is_file(), "missing macOS Clang runtime: {}", archive.display());
    println!("cargo:rustc-link-arg={}", archive.display());
    println!("cargo:rustc-link-lib=framework=Carbon");
    println!("cargo:rustc-link-lib=framework=ApplicationServices");
    println!("cargo:rustc-link-arg=-Wl,-rpath,/usr/lib/swift");
}
