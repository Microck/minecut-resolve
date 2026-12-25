mod audio;
mod cli;
mod detect;
mod eval;
mod model;
mod num;
mod plan;
mod probe;
mod process;
mod visual;

fn main() {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    std::process::exit(cli::main(&arguments));
}
