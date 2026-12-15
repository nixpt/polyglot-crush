# polyglot-crush

> **Security warning: granting `polyglot.*` means running code as yourself.**
> The `@python`, `@javascript` and `@bash` blocks are ordinary processes of
> your user, outside Crush's capability model: `--fs-root`, `--fs` and the
> other grants do **not** confine them, and the blocks can read and write
> anything you can. Run this capsule only on code you have read, in a
> directory you control (not a downloaded dataset folder), with
> `POLYGLOT_WORK` set to a private directory, ideally inside your own
> container or VM. Since 0.1.1 the capsule also refuses to start unless
> `POLYGLOT_WORK` is private, `POLYGLOT_ROOT` is absolute and
> `PYTHONSAFEPATH` is set (see below).

A CSV profiler that hands each part of the job to the runtime that does it
best, all orchestrated from Crush:

| step | runtime | why this one |
| --- | --- | --- |
| parse the CSV | **Crush** (`csv-crush`) | RFC 4180 quoting, and the report is assembled here |
| statistics | **Python + NumPy** | tolerant numeric parsing, percentiles, sample std |
| canonical report + digest | **Node** | sort keys once over stats, audit and warnings, then SHA-256 it; the same text is what `--json` prints |
| strict numeric audit | **Rust**, compiled at run time | strict `f64` parsing finds `1_000`, `NaN`, `inf` that Python accepts |

Crush has no `@rust` block (`@rust` is refused: *not available in this host:
polyglot.rust*), so the Rust step is a real source file compiled by `rustc`
inside a `@bash` block. That is the interesting part: a capsule can use the Rust
toolchain without shipping a binary or a build step of its own.

## Quick start

```sh
cd examples/polyglot-cli
./run.sh fixtures/clean.csv
```

```text
| column | n | mean | std | p25 | p50 | p75 |
|---|---|---|---|---|---|---|
| score | 4 | 8.625 | 1.377 | 7.750 | 8.750 | 9.625 |
| age | 4 | 39.750 | 4.113 | 36.750 | 39.000 | 42.000 |

digest: e4a0395f9146100a
rows audited: 4
```

### JSON output for pipelines

`--json` prints the canonical report itself: keys sorted, no whitespace, the
same bytes the digest is taken over. So a consumer can check the digest with any
SHA-256 tool:

```sh
$ ./run.sh --json fixtures/clean.csv | tr -d '\n' | sha256sum | cut -c1-16
e4a0395f9146100a
```

The document is `{audit, numeric, stats, warnings}`: the Rust audit, the
profiled column names, the per-column statistics, and the warnings Crush
derived from the audit. Floats are JSON numbers (so `39.75`, not `"39.750"`);
the rounded fixed-width form exists only in the Markdown table.

```sh
./run.sh --json fixtures/clean.csv   # canonical JSON, the text the digest hashes
./run.sh fixtures/messy.csv          # reports 1_000 / NaN / inf, exits 0
./run.sh --strict fixtures/messy.csv # same report, exits 1
./run.sh fixtures/text.csv           # exits 1: no numeric columns
```

`run.sh` needs `POLYGLOT_WORK` set first; it does not pick a default:

```sh
export POLYGLOT_WORK="$(mktemp -d)"   # mktemp -d creates it with mode 0700
```

An empty scratch directory makes a run compile the helper (**0.27 s** with a
warm `rustc`; about **1.4 s** the first time the toolchain runs on this host).
Later runs reuse the binary and take **0.20 s**.

## How it is wired

```text
Crush  ── csv_parse ──▶ header + rows
  │
  ├─ @python (NumPy)  ── stats ──▶ Crush variables
  │                     writes $POLYGLOT_WORK/input.csv
  ├─ @bash            ── rustc rust/audit.rs, run it
  │                     writes $POLYGLOT_WORK/audit.json
  ├─ @python          ── reads audit.json ──▶ Crush variable
  └─ @javascript      ── canonical JSON + SHA-256 ──▶ digest, Markdown table
```

Values cross as JSON (Int/Float/String/Bool/Null/Array/Object), so arrays and
maps pass in both directions. Guest state does not persist: every block is a
fresh interpreter, and only the names declared after `->` come back.

### The scratch-directory contract

`@bash` blocks receive **no** Crush variables (crush-ast #255) and cannot return
values, so the three guests meet in a directory:

| variable | meaning | requirement |
| --- | --- | --- |
| `POLYGLOT_ROOT` | capsule checkout containing `rust/audit.rs` | required, absolute path (`.` and relative paths are refused) |
| `POLYGLOT_WORK` | scratch directory for `input.csv`, `audit.json`, the compiled helper | required, absolute, exists, owned by you, mode `0700`, not a symlink |
| `PYTHONSAFEPATH` | keeps the working directory off `sys.path` in `@python` blocks | required, any non-empty value; needs Python 3.11+ |

There are no defaults: a run that does not meet these refuses to start, before
any block writes a file, with a message saying what to fix. `run.sh` and
`run-tests.sh` export the three; if you call `polyglot_profile` from your own
program, set them yourself.

**The Rust helper.** The capsule only ever executes a helper it built. It
copies `rust/audit.rs` into `POLYGLOT_WORK`, hashes that copy and caches the
build as `$POLYGLOT_WORK/audit-<sha256 of audit.rs>` with a `.sha256` record
of the binary beside it. A cached helper is run only if it is a regular file,
owned by you, whose hash still matches its record; anything else under that
name is refused (delete it to rebuild), and helpers under any other name are
never run. Because `POLYGLOT_WORK` must be private, other users cannot place
files in it; the record catches a stale or altered cache entry.

**Python blocks.** The block syntax runs `python3 -c`, so `python3 -I` is not
available. The equivalent used instead is `PYTHONSAFEPATH` (required, so the
working directory is never on `sys.path`, including for the host's own
marshaling code) plus a `sys.path` filter at the top of every `@python` block.
`PYTHONPATH`, site hooks and other user-controlled interpreter settings are
still yours to control.

## API

```crush
import polyglot { polyglot_profile, polyglot_report }

let outcome = polyglot_profile(csv_text, ",")
if outcome.ok {
    print(polyglot_report(outcome.value))
} else {
    print(outcome.error)   // "no numeric columns", "need a header row and ..."
}
```

`outcome.value` holds `columns`, `stats` (per column: `n`, `nonfinite`, `mean`,
`std`, `min`, `p25`, `median`, `p75`, `max`), `audit` (Rust's per-column
`strict`/`nonfinite`/`loose_only`/`loose_example`/`blank`, plus `rows`),
`digest`, `table`, `warnings`, and `canon` (the canonical JSON `--json` prints;
`digest` is `sha256(canon)[:16]`).

## Capabilities

The library uses **no Crush filesystem capabilities**: the scratch files are
written by the Python blocks, which run with the host's own authority. What it
does need is the polyglot lane:

```sh
crush run --polyglot …
```

The CLI example additionally reads the file you name:

```sh
--polyglot --fs --fs-root "$PWD"
```

`capsule.toml` declares `polyglot.python`, `polyglot.javascript` and
`polyglot.bash`; the CLI declares `fs.exists`/`fs.read` too. `crush-run caps`
confirms it:

```text
$ crush-run caps -L src -L ../csv-crush/src examples/polyglot-cli/main.crush
  needs these grants to run:
    --fs: fs.exists, fs.read
    --polyglot: polyglot.bash, polyglot.javascript, polyglot.python
```

`squeeze check` reports the library's polyglot declarations as "never used":
its scan starts from an entry `main`, and a library capsule has none. The
declarations are still correct for anyone importing the capsule.

## Requirements

`crush doctor` covers the interpreters; NumPy is not part of that check:

```sh
crush doctor                          # python3, node, bash
python3 -c 'import numpy'             # the statistics step
rustc --version                       # the audit step
```

`run-tests.sh` and `examples/polyglot-cli/tests.sh` skip with a message when one
is missing, so `./check-crush.sh` stays green on a host without the toolchain.

## Things this capsule learned the hard way

- **A module cannot contain `use @lang …`.** It is init code, so the compiler
  rejects it in an imported module; put `import numpy` / `require("node:crypto")`
  inside the blocks.
- **JavaScript outputs must be declared with `const`/`let`.** A bare
  `digest = …` is not recognised by the binding check, while Python accepts a
  bare assignment.
- **Object shorthand is not scanned for injection.** `{numeric, stats}` left
  both undefined inside the block; `{numeric: numeric, stats: stats}` works.
- **NaN and Infinity cannot cross the boundary.** They are not valid JSON, and
  the failure surfaces as `@python block produced no marshaled outputs`; the
  code counts non-finite values and keeps them out of the stats instead.
- **`@bash` marshals nothing**, and its stdout is program output, so the Rust
  helper writes a file and stays silent.
- **Polyglot is ambient authority.** `--polyglot` blocks run as your user
  outside the capability model; only enable it for programs you trust (see the
  warning at the top).
- **Fresh interpreter per block**, so NumPy is imported once per block, not once
  per run.

## Tests

```sh
./run-tests.sh                      # crush-test suite: stats, warnings, digest, errors
./tests/negative.sh                 # refusals: unsafe work dir/root, planted helper, shadow modules
                                    # (run-tests.sh runs it too)
./examples/polyglot-cli/tests.sh    # CLI: exit codes, output, digest determinism
./scripts/style.sh                  # polish fmt + lint
./check-crush.sh polyglot-crush     # all three, from the workspace root
```

The CLI checks cover a quoted field (`"hopper, jr"`), loose numbers (`1_000`),
non-finite values (`NaN`, `inf`), a hex-looking value (`0x10`), a table with no
numbers, a missing file, and the digest tie between `--json` and the table
(sha256 of the JSON must equal the reported prefix).

## License

Licensed under either of [MIT](LICENSE-MIT) or [Apache License 2.0](LICENSE-APACHE) at
your option.
