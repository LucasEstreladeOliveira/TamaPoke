fn main() {
    embuild::espidf::sysenv::output();
    // the clock's fallback of last resort when there's no SNTP and nothing stored
    let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
    println!("cargo:rustc-env=TP_BUILD_TIME={now}");
}
