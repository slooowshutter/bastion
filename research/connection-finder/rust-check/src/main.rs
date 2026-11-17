// argv[1]: the one regex (Rust flavor). argv[2] (optional): one branch per line, for the RegexSet mode.
// Reads lines from stdin, prints the winning group name per line ("-" for none). Timings go to stderr.
use std::io::{self, BufRead, Write};
use std::time::Instant;

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let lines: Vec<String> = io::stdin().lock().lines().map(|l| l.unwrap()).collect();
    let out = io::stdout();
    let mut out = out.lock();
    let t = Instant::now();
    if let Some(set_file) = args.get(2) {
        // RegexSet: every branch as its own anchored pattern, the lowest index that matches wins.
        let text = std::fs::read_to_string(set_file).unwrap();
        let mut names = Vec::new();
        let mut pats = Vec::new();
        for row in text.lines() {
            let (name, pat) = row.split_once('\t').unwrap();
            names.push(name.to_string());
            pats.push(pat.to_string());
        }
        let set = regex::RegexSetBuilder::new(&pats).size_limit(256 << 20).dfa_size_limit(256 << 20).build().unwrap();
        eprintln!("set: compile {:?}", t.elapsed());
        let t = Instant::now();
        for line in &lines {
            let hit = set.matches(line).iter().next();
            writeln!(out, "{}", hit.map(|i| names[i].as_str()).unwrap_or("-")).unwrap();
        }
        eprintln!("set: match {} lines {:?}", lines.len(), t.elapsed());
    } else {
        let source = std::fs::read_to_string(&args[1]).unwrap();
        let re = regex::RegexBuilder::new(source.trim_end()).size_limit(256 << 20).dfa_size_limit(256 << 20).build().unwrap();
        let names: Vec<Option<&str>> = re.capture_names().collect();
        eprintln!("one regex: compile {:?}", t.elapsed());
        let t = Instant::now();
        for line in &lines {
            let name = re.captures(line).and_then(|c| (1..names.len()).find(|&i| c.get(i).is_some()).and_then(|i| names[i]));
            writeln!(out, "{}", name.unwrap_or("-")).unwrap();
        }
        eprintln!("one regex: match {} lines {:?}", lines.len(), t.elapsed());
    }
}
