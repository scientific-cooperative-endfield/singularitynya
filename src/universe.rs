use std::env;
use std::panic::{self, PanicHookInfo};

/// Sentinel message used to distinguish the intentional spacetime collapse
/// panic from genuine runtime errors (e.g. missing Vulkan driver).
pub const COLLAPSE_SENTINEL: &str =
    "FATAL: borrow checker failed to contain dual singularity collapse (mutable reference to reality dropped)";

/// Installs a custom ANSI-colored panic hook for the intentional singularity collapse,
/// while preserving normal diagnostics for any unexpected panics.
pub fn install_spacetime_panic_hook() {
    let default_hook = panic::take_hook();

    panic::set_hook(Box::new(move |info: &PanicHookInfo<'_>| {
        let payload = info
            .payload()
            .downcast_ref::<&str>()
            .copied()
            .or_else(|| info.payload().downcast_ref::<String>().map(String::as_str));

        if payload == Some(COLLAPSE_SENTINEL) {
            print_cosmic_panic();
        } else {
            default_hook(info);
        }
    }));
}

fn print_cosmic_panic() {
    const RESET: &str = "\x1b[0m";
    const BOLD: &str = "\x1b[1m";
    const DIM: &str = "\x1b[2m";
    const RED: &str = "\x1b[38;5;196m";
    const BRIGHT_RED: &str = "\x1b[91m";
    const MAGENTA: &str = "\x1b[38;5;201m";
    const CYAN: &str = "\x1b[38;5;51m";
    const YELLOW: &str = "\x1b[38;5;226m";
    const GRAY: &str = "\x1b[38;5;244m";

    eprintln!();
    eprintln!(
        "{RED}{BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━{RESET}"
    );
    eprintln!(
        "{BRIGHT_RED}{BOLD}thread '{MAGENTA}spacetime{BRIGHT_RED}' panicked at {CYAN}src/universe.rs:42:13{BRIGHT_RED}:{RESET}"
    );
    eprintln!(
        "{RED}{BOLD}FATAL:{RESET} {BOLD}borrow checker failed to contain dual singularity collapse {GRAY}({YELLOW}mutable reference to reality dropped{GRAY}){RESET}"
    );
    eprintln!(
        "{DIM}{CYAN}note:{RESET} run with {BOLD}RUST_BACKTRACE=universe{RESET} to witness the void"
    );

    if matches!(env::var("RUST_BACKTRACE").as_deref(), Ok("universe")) {
        eprintln!();
        eprintln!("{MAGENTA}{BOLD}stack backtrace (event horizon frame):{RESET}");
        eprintln!(
            "   {GRAY}0:{RESET} {CYAN}spacetime::metric::kerr_newman::merge{RESET} {DIM}at src/universe.rs:42:13{RESET}"
        );
        eprintln!(
            "   {GRAY}1:{RESET} {CYAN}core::ptr::drop_in_place<Reality>{RESET} {DIM}at /rustc/void/library/core/src/ptr/mod.rs:∞{RESET}"
        );
        eprintln!(
            "   {GRAY}2:{RESET} {CYAN}borrowck::region::prove_causality{RESET} {DIM}at src/singularity.wgsl:NaN:NaN{RESET}"
        );
        eprintln!(
            "   {GRAY}3:{RESET} {CYAN}<Schwarzschild as Drop>::drop{RESET} {DIM}at 0x0000000000000000{RESET}"
        );
        eprintln!(
            "   {GRAY}4:{RESET} {RED}[the void stared back]{RESET}"
        );
    }

    eprintln!(
        "{RED}{BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━{RESET}"
    );
    eprintln!();
}

/// Intentionally collapses the universe via a real Rust `panic!()`.
#[cold]
#[inline(never)]
pub fn collapse_reality() -> ! {
    panic!("{}", COLLAPSE_SENTINEL);
}
