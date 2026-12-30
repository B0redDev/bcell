# Working on bcell

Long-term memory for coding agents, in Blood: a command-line program, an omp extension in TypeScript, and nothing else.
`README.md` says what it does for its users; this file is for changing it.

## Commands

```sh
blood check && blood lint         # three `silent_try_discard` advices are known
blood test --skip-tag model       # unit tests, no model needed
blood test --tag model            # token ids and vectors against Hugging Face, from tests/golden.json
blood build bcell.main -o bcell
bun test omp                      # the extension
tests/e2e.sh                      # the built ./bcell: command line, hooks, MCP and sync. Build first
```

- **Any change of the search** (thresholds, ranking, tokenizer, common words): also run `tools/quality.py` before and
  after. It asks questions about a frozen copy of your own memories and compares the answers with the accepted ones; its
  first lines say how to set it up. A new threshold needs such numbers, not one example.
- CI runs all but `quality.py` on Linux at every push. For a Mac, start it by hand: `gh workflow run ci.yml`. GitHub often
  has none free, and the job then fails without running.
- `tools/golden.py` regenerates `tests/golden.json`.

**Never experiment on the real memories.** `~/.local/share/bcell` is somebody's, and with a hub a mistake reaches their
other computers. Use a folder of its own, set per command rather than exported:

```sh
home=$(mktemp -d) && ln -s ~/.local/share/bcell/models "$home/models"
BCELL_HOME=$home ./bcell retain "…"
```

`bcell` on the `PATH` is often a link to this checkout, so a build replaces the program that running agents use.

## Layout

| File | What it holds |
|---|---|
| `src/main.blood` | Commands, MCP server, Mnemopi import |
| `src/store.blood` | The database: schema, writing, ranking, pins, daily backup |
| `src/sync.blood` | Changes, merging, and the two sides of `bcell sync` |
| `src/hook.blood` | Events of Claude Code and Codex, and which project a folder belongs to |
| `src/secrets.blood` | What gets masked |
| `src/repeats.blood` | The report of repeated facts |
| `src/browse.blood` | The terminal browser |
| `src/map.blood` | Its map: where the dots go, and drawing them |
| `src/tokenizer.blood`, `src/encoder.blood` | The model, read in place from its files |
| `src/*_tests.blood` | Unit tests of the file they are named after |
| `omp/bcell.ts` | The omp extension. It runs `bcell` for everything; only finding the project in use is its own |

## What breaks silently

- **Storing text.** Only `retain` masks secrets, so every new way in goes through it. What else writes a prompt to disk,
  such as the session file of the hooks, calls `mask_secrets` itself.
- **Changing a memory.** Open the database with `open_writer`, change it in one transaction, and call `mark` for each
  memory added, changed or deleted: without it the change never leaves this computer. `insert_memory` and `delete_memory`
  keep the word index in step. Moving a memory to another project changes its hash, so it is one gone and one new.
- **Schema.** `SCHEMA` runs only on a database without the `progress` table. A new table or column needs a step of its own
  in `open_writer`, and readers can meet a database that has not had it yet.
- **Messages of `sync`.** A change to `Change`, `Request` or `Reply` that an older bcell would misread raises
  `SYNC_FORMAT`.
- **Kinds.** `fact`, `pinned` and `turn`. A pinned fact is still a fact: test for `turn`, not for `fact`.
- **Locks.** An open store holds the lock file, shared or exclusive, and other sessions wait for it. Close it before
  running the model or ssh.
- **Failures.** Memory never blocks a prompt: the extension swallows errors of a recall, and `bcell hook` exits 1, which
  the agents ignore. Exit 2 would block the prompt.
- **Output.** Standard output is one JSON value that programs parse. Messages go to standard error.
- **Two callers.** What a session gets, and when, is decided twice: in `omp/bcell.ts` and in `src/hook.blood`. Change
  both.

## Conventions

- Everything is in English: code, comments, commits, docs. Tests also hold Italian text, because the search must work in
  both languages.
- This repository is public. Tests, docs and screenshots use made-up people and projects (Mario Rossi, Aurora, Zephyr),
  never real memories. Keys in tests are put together at run time, so that scanners don't take them for leaks.
- Comments say why, in a line or two. A deliberate shortcut is marked `ponytail:` with its limit and what to do past it.
- Prefer the standard library and the packages already in `package.blood` to a new dependency.
- Commits: `feat:`, `fix:`, `docs:`, `test:` or `ci:`, and a subject that says what changes for the user.
- What a user can see changes in `README.md` in the same commit. The numbers there are measured: measure again when you
  change what they describe.

## Blood

The version is in `package.blood`, and CI installs that one. The language changes between versions and is not in your
training data: `blood guide`, `blood show --docs NAME` and `blood map --sig 'std.text.*'` answer from the installed one.

- In a string `$$` is a dollar sign; `$name` and `${…}` interpolate.
- A closure cannot be kept in a variable: write a `priv fn`.
- Testing for a failure needs parentheses: `(try f()) is .Err(_)`.
- `Map` and `Set` are open to crafted keys: fine for ids and hashes made here.
