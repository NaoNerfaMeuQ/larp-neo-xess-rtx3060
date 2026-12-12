fn main() {
    println!("cargo:rustc-link-search=native=target/native");
    println!("cargo:rustc-link-lib=static=larpbench_native_overlay");
    println!("cargo:rerun-if-changed=src/native_overlay.cpp");
}
