// Strict numeric audit for the polyglot capsule.
//
// Reads a CSV file (argv[1]) and reports, per column, how many non-empty
// fields parse as f64 under Rust's strict rules, how many of those are
// non-finite, and which fields look numeric to a looser parser (Python's
// float(), numpy) but not to Rust: "1_000" and the nan/infinity spellings are
// the practical cases.
//
// Prints one JSON object on stdout:
//   {"ok":true,"rows":N,"columns":[
//      {"name":...,"strict":N,"nonfinite":N,"loose_only":N,
//       "loose_example":"...","blank":N}]}
use std::env;
use std::fs;

fn split_csv_line(line: &str) -> Vec<String> {
    let mut fields = Vec::new();
    let mut cur = String::new();
    let mut in_quotes = false;
    let mut chars = line.chars().peekable();
    while let Some(c) = chars.next() {
        if in_quotes {
            if c == '"' {
                if chars.peek() == Some(&'"') {
                    cur.push('"');
                    chars.next();
                } else {
                    in_quotes = false;
                }
            } else {
                cur.push(c);
            }
        } else if c == '"' && cur.is_empty() {
            in_quotes = true;
        } else if c == ',' {
            fields.push(std::mem::take(&mut cur));
        } else {
            cur.push(c);
        }
    }
    fields.push(cur);
    fields
}

/// True when the cell is not a strict f64 but a tolerant parser accepts it.
fn loose_numeric(cell: &str) -> bool {
    let t = cell.trim();
    if t.is_empty() || t.parse::<f64>().is_ok() {
        return false;
    }
    let lower = t.to_ascii_lowercase();
    if matches!(
        lower.as_str(),
        "nan" | "+nan" | "-nan" | "inf" | "+inf" | "-inf" | "infinity" | "+infinity" | "-infinity"
    ) {
        return true;
    }
    let body = t.trim_start_matches(['+', '-']);
    body.contains('_') && body.replace('_', "").parse::<f64>().is_ok()
}

fn json_escape(s: &str) -> String {
    let mut out = String::new();
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out
}

fn main() {
    let path = match env::args().nth(1) {
        Some(p) => p,
        None => {
            eprintln!("usage: audit <file.csv>");
            std::process::exit(2);
        }
    };
    let text = match fs::read_to_string(&path) {
        Ok(t) => t,
        Err(e) => {
            eprintln!("audit: {path}: {e}");
            std::process::exit(2);
        }
    };
    let rows: Vec<Vec<String>> = text
        .split('\n')
        .map(|l| l.strip_suffix('\r').unwrap_or(l))
        .filter(|l| !l.is_empty())
        .map(split_csv_line)
        .collect();
    if rows.is_empty() {
        println!("{{\"ok\":false,\"error\":\"empty csv\"}}");
        return;
    }
    let header = &rows[0];
    let body = &rows[1..];

    let mut columns = Vec::new();
    for (j, name) in header.iter().enumerate() {
        let mut strict = 0usize;
        let mut nonfinite = 0usize;
        let mut loose_only = 0usize;
        let mut loose_example = String::new();
        let mut blank = 0usize;
        for row in body {
            let cell = row.get(j).map(String::as_str).unwrap_or("");
            if cell.trim().is_empty() {
                blank += 1;
                continue;
            }
            match cell.trim().parse::<f64>() {
                Ok(v) => {
                    strict += 1;
                    if !v.is_finite() {
                        nonfinite += 1;
                    }
                }
                Err(_) => {
                    if loose_numeric(cell) {
                        loose_only += 1;
                        if loose_example.is_empty() {
                            loose_example = json_escape(cell.trim());
                        }
                    }
                }
            }
        }
        columns.push(format!(
            "{{\"name\":\"{}\",\"strict\":{},\"nonfinite\":{},\"loose_only\":{},\"loose_example\":\"{}\",\"blank\":{}}}",
            json_escape(name),
            strict,
            nonfinite,
            loose_only,
            loose_example,
            blank
        ));
    }

    println!(
        "{{\"ok\":true,\"rows\":{},\"columns\":[{}]}}",
        body.len(),
        columns.join(",")
    );
}
