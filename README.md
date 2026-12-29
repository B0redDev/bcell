# bcell

Long-term memory for coding agents. What you decide in one session, the next one knows: in omp, Claude Code, Codex and
any MCP client, on every computer you work on.

![bcell browse: projects on the left, facts in the middle, the open one on the right](docs/browse.png)

- **It remembers by itself.** Every finished turn is saved, and a new session starts with the memories close to its
  first prompt.
- **It finds by meaning, not only by words.** "How do we save amounts of money?" finds "Prices are stored in cents".
- **It stays on your machine.** One native binary, one SQLite file and a small model that runs in the same process: no
  server and no API key.
- **It is fast.** A search takes about 30 ms, so your prompt doesn't wait.
- **It keeps secrets out.** Keys, tokens and passwords are [masked](#secrets) before anything is stored.
- **It follows you.** Several computers can [share one memory](#several-computers) over ssh.

bcell is written in [Blood](https://github.com/anomalyco/blood), a young language, and is a work in progress itself.

## Install

You need Linux on x86-64 with AVX2, or macOS 15 on Apple silicon, with
[Blood](https://github.com/anomalyco/blood) 0.0.25, Clang 16 or newer, and `curl`.

```sh
git clone https://github.com/B0redDev/bcell && cd bcell
blood build bcell.main -o bcell
scripts/fetch-model.sh                      # 490 MB from Hugging Face, checksums verified
ln -s "$PWD/bcell" ~/.local/bin/bcell       # any folder on your PATH
```

Try it:

```sh
bcell retain --project shop "Prices are stored in cents, as integers."
bcell recall --project shop "How do we save amounts of money?"
```

Then connect your agent.

## Connect your agent

### omp

```sh
ln -s "$PWD/omp/bcell.ts" ~/.omp/agent/extensions/bcell.ts
```

This does everything: it recalls, saves each finished turn, and adds the tools `bcell_recall`, `bcell_retain` and
`bcell_forget`.

### Claude Code and Codex

Put this in `~/.claude/settings.json` for Claude Code, or in `~/.codex/hooks.json` for Codex, which then asks you to
trust it with `/hooks`:

```json
{
  "hooks": {
    "SessionStart": [{ "hooks": [{ "type": "command", "command": "bcell hook", "timeout": 5 }] }],
    "UserPromptSubmit": [{ "hooks": [{ "type": "command", "command": "bcell hook", "timeout": 5 }] }],
    "Stop": [{ "hooks": [{ "type": "command", "command": "BLOOD_THREADS=2 bcell hook", "timeout": 30 }] }]
  }
}
```

Don't make the `Stop` hook `async`: a session that closes right after its answer would lose the turn.

The hooks recall and save. For the tools to search, save and delete memories, add the MCP server too:

```sh
claude mcp add --scope user bcell -- bcell mcp
codex mcp add bcell -- bcell mcp
```

### Any other MCP client

`bcell mcp` serves the tools `recall`, `retain` and `forget` over stdio. Without hooks, the agent remembers only what it
decides to save.

## What it remembers

**Facts** are short sentences an agent saves because later sessions need them: a decision, a preference, a detail of the
project. They come first in every search. **Conversations** are your prompts with their answers, saved as they are.

Each memory belongs to a **project**, the name of its git repository, which all its worktrees share. A session sees the
memories of its project and the global ones; outside a repository it sees them all.

When a session gets them:

| When | What |
|---|---|
| At the start | The [pinned facts](#pinned-facts) |
| First prompt of at least three words, or two in a question | The five closest memories |
| Later prompts | Up to two facts, only if clearly about the prompt and new to the session |
| Whenever the agent asks | What it searches for, with its tools |

Common words such as "with" or "della" don't count as words of a prompt.

### Reading and correcting it

Your agents take facts as true, so look at them now and then: `bcell browse` opens on them.

| Key | What it does |
|---|---|
| `/` | Searches by words or meaning |
| `←` `→` | Changes project |
| `f` | Switches between the facts and every memory |
| `p` | Pins or unpins a fact |
| `x`, then `y` | Deletes a memory |
| `q` | Quits |

### Pinned facts

A search brings a fact only when the prompt is close to it. Pin the ones that must always be there, such as "never push
without asking": they open every session of their project, or every session at all if they are global, and outlive a
compaction.

Press `p` in the browser, run `bcell pin ID`, or ask your agent. One session gets at most 2000 bytes of them; past that,
`pin` fails until you unpin one. A new pin reaches the sessions that start after it.

### Repeated facts

A fact you keep telling your agents is one they don't get in time. Ask an agent to run `bcell repeats` and tell you which
ones those are, then pin them, or write them more clearly if they are pinned already.

For each fact the command names up to ten of your messages, from sessions that began after the fact was saved. They are
the closest in meaning, not proof: most only share the topic, so the agent has to read them.

### Secrets

Before a text is stored, `[secret]` takes the place of:

- private keys, and tokens with a known prefix, such as those of OpenAI, Anthropic, GitHub, AWS, Slack and Stripe;
- the password in a URL such as `postgres://user:password@host`;
- a value of at least 8 characters, with letters and digits, given to a name such as `password`, `token` or `api_key`:
  `API_KEY=…`, `"password": "…"`, `the password is …`;
- a word on its own of 16 characters or more that mixes small letters, capitals and at least three digits.

This is a net, not a guarantee: a password made only of letters, or a short one told in other words, is stored.

## Several computers

One of them, the hub, keeps the memories of all: choose one that is always on and that the others reach by ssh. Install
bcell there, on the `PATH` of ssh commands, then run this once on each of the others:

```sh
bcell sync my-server   # its ssh name
```

From then on each computer sends its changes to the hub, and receives those of the others, after every change and at the
start of a session. This happens in the background. Every computer keeps a full copy and searches that, so nothing waits
for the network, and changes made offline go with the next sync. When two computers change the same memory, the later
change wins. Agents on the hub use its database directly.

- **ssh must not ask for anything.** If your key wants a password or a touch, make one only for bcell and limit it on the
  hub, in `~/.ssh/authorized_keys`: `restrict,command="bcell merge" ssh-ed25519 …`.
- **The hub holds the memories unencrypted**, like every other copy.
- **It is not a backup.** A memory you forget is forgotten everywhere.
- **Update bcell on all of them together.** If their versions cannot talk, `sync` says so and changes nothing.

To stop, delete `~/.local/share/bcell/hub`.

## Commands

Your agents use most of these for you. Each prints one JSON value, except `browse`; a text comes from standard input when
omitted or `-`. `bcell COMMAND --help` lists the options.

| Command | What it does |
|---|---|
| `retain TEXT` | Stores a fact, or a conversation with `--kind turn`. Returns the `similar` older facts, which it may replace, and how many secrets it `masked`. |
| `recall QUERY` | Finds the closest memories; `--all` searches every project |
| `list` | Prints the newest facts; `--kind turn` for conversations, `--pinned` for the pinned facts |
| `browse` | Opens the browser |
| `show ID` | Prints one memory |
| `forget ID...` | Deletes memories |
| `move --project P ID...` | Gives memories to another project, or makes them global without `--project` |
| `pin ID...`, `unpin ID...` | Gives facts to every session, or stops doing so |
| `repeats` | Prints the facts you may have had to [repeat](#repeated-facts) |
| `sync [HOST]` | Exchanges changes with the [hub](#several-computers) |
| `stats` | Counts memories per project, and says when the last sync was |
| `import-mnemopi DIR` | Imports the conversations of omp's Mnemopi backend |
| `hook`, `mcp`, `merge` | Run by Claude Code and Codex, by MCP clients, and by `sync` on the hub |
| `bench`, `embed`, `tokenize`, `model prepare` | For working on the model |

## Files and settings

Everything is in `~/.local/share/bcell`: the database `bcell.db`, the model, and `backup/`. The first write of each day
copies the database there, and the last seven copies are kept. To go back to one, copy it over `bcell.db`; with a hub,
what was deleted since then is deleted again at the next sync.

| Variable | Default | What it sets |
|---|---|---|
| `BCELL_HOME` | `~/.local/share/bcell` | The folder |
| `BCELL_MIN_COSINE` | `0.84` | How similar a memory must be to count as related; see [below](#how-it-searches) |

## How it searches

A search ranks memories twice, by shared words (BM25) and by meaning (the
[multilingual-e5-small](https://huggingface.co/intfloat/multilingual-e5-small) model), and merges the two rankings. Facts
and conversations are ranked apart, so that many conversations don't push a fact out.

A memory must also pass a threshold, or an unrelated prompt would always bring something. By similarity (cosine), it is:

| Memory | Passes from |
|---|---|
| Fact of the project at hand | 0.80 |
| Fact of a project the query names | 0.82 |
| Any other fact | 0.84; from 0.822 it comes last, if there is room |
| Conversation | 0.858 |
| Any memory that shares at least two words with the query, and 40% of them | 0.822 |
| Any memory with all the words of the query | any |
| Fact, for a later prompt of a session | 0.84, and it must share words too: 10% of them, or for a global fact two and 40% |

Rare words weigh more in those percentages.

### Limits

- **Languages.** Questions and memories in the same language work best. Across languages the right memory ranks first, but
  may stay under the threshold: in a small test, English questions found every Italian fact, and Italian questions half
  of the English ones.
- **Long passages.** A text is split into passages of up to 1200 bytes, and the model reads the first 512 tokens of each.
  The tail of dense code can pass that, and then counts only for word search.
- **Size.** Every search compares the query with all the memories in scope, which stays fast up to about 200,000
  passages.
- **Ids.** An id names a memory on one computer only.
- **Unicode.** Text is expected in the NFC form, the one keyboards and editors produce.

### Speed

`bcell bench` on a Ryzen 7 9800X3D (8 cores, WSL2), median of 20 runs:

| Text | Time |
|---|---|
| Query, 12 tokens | 6.8 ms |
| Passage, 256 tokens | 46 ms |

## Development

[AGENTS.md](AGENTS.md) says how the code is laid out, what to run and what to watch for, for people as well as agents.

## License

[MIT](LICENSE). The model is MIT too, by its authors.
