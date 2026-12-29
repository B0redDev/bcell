#!/usr/bin/env bash
# End-to-end check of the built ./bcell against a throwaway database. Needs python3 and the model.
set -euo pipefail
cd "$(dirname "$0")/.."

models="${BCELL_HOME:-$HOME/.local/share/bcell}/models"
export BCELL_HOME
BCELL_HOME=$(mktemp -d)
trap 'rm -rf "$BCELL_HOME"' EXIT
ln -s "$models" "$BCELL_HOME/models"

fail() { echo "FAIL $1: $2" >&2; exit 1; }
expect() { # name got want
  [[ "$2" == *"$3"* ]] || fail "$1" "got '$2', want '$3'"
  echo "ok   $1"
}
# Evaluates a Python expression over the JSON on stdin, as x.
json() { python3 -c 'import json, sys; x = json.load(sys.stdin); print(eval(sys.argv[1]))' "$1"; }
top() { ./bcell recall "$@" | json 'x[0]["text"] if x else ""'; }
retain() { ./bcell retain --project "$@"; }

expect "recall without a database" "$(./bcell recall "gatto")" "[]"

cat_id=$(retain demo "Il gatto di Mario si chiama Pallina." | json 'x["ids"][0]')
retain demo "La cache HTTP davanti al sito scade dopo dieci minuti." >/dev/null
retain demo "The deploy script restarts the worker after running migrations." >/dev/null
retain demo "Perché l'università è così lontana? Città, caffè, più, già." >/dev/null
retain other "Segreto di un altro progetto." >/dev/null

expect "same meaning, no shared word" "$(top --project demo "come si chiama il micio?")" "Pallina"
expect "across languages" "$(top --project demo "how long are pages cached?")" "cache HTTP"
expect "shared words" "$(top --project demo "worker restart after migrations")" "deploy script"
[[ "$(./bcell recall --project demo "segreto")" != *Segreto* ]] || fail "project isolation" "a row of other leaked"
echo "ok   project isolation"
expect "--all crosses projects" "$(./bcell recall --all "segreto")" "Segreto"
expect "text on standard input" "$(echo "segreto" | ./bcell recall --project other -)" "Segreto"

expect "--min-words skips a shorter query" "$(./bcell recall --project demo --min-words 3 "e il gatto Pallina")" "null"
expect "--min-words lets a question be one word shorter" "$(top --project demo --min-words 3 "e il gatto Pallina?")" "Pallina"
expect "--min-words keeps a long enough query" "$(top --project demo --min-words 3 "il gatto Pallina di Mario")" "Pallina"

old_id=$(retain facts "La soglia del coseno di bcell è 0,80." | json 'x["ids"][0]')
retain facts "Il gatto di Mario si chiama Pallina." >/dev/null
retain facts --kind turn "User: qual è la soglia del coseno di bcell? Assistant: la soglia è 0,80." >/dev/null
new=$(retain facts "La soglia del coseno di bcell ora è 0,84.")
[[ "$(json '[h["id"] for h in x["similar"]]' <<<"$new")" == "[$old_id]" ]] || fail "similar facts" "$new"
echo "ok   a new fact names only the one it may replace"
expect "facts come before turns" "$(./bcell recall --project facts "qual è la soglia del coseno di bcell?" | json '[h["kind"] for h in x][-1] + x[0]["kind"]')" "turnfact"

expect "same text twice" "$(retain demo "Il gatto di Mario si chiama Pallina.")" '"stored":0,"duplicates":1'

expect "a secret is masked" "$(retain vault "La password di staging è nel vault, password: Tr0ub4dor99 per ora.")" '"stored":1,"duplicates":0,"masked":1'
expect "the text around a secret stays" "$(./bcell list --project vault | json 'x[0]["text"]')" "password: [secret] per ora."

pin_id=$(retain pins "Le risposte vanno scritte in italiano." | json 'x["ids"][0]')
expect "pin" "$(./bcell pin "$pin_id")" '{"pinned":1}'
expect "list --pinned" "$(./bcell list --pinned --project pins | json '[(h["kind"], h["text"]) for h in x]')" "[('pinned', 'Le risposte vanno scritte in italiano.')]"
expect "a pinned fact stays in its project" "$(./bcell list --pinned --project "")" "[]"
expect "unpin" "$(./bcell unpin "$pin_id") $(./bcell list --pinned)" '{"unpinned":1} []'

segreto_id=$(./bcell recall --project other "segreto" | json 'x[0]["id"]')
copy_id=$(retain other "Il gatto di Mario si chiama Pallina." | json 'x["ids"][0]')
expect "move, except a text already there" "$(./bcell move --project demo "$segreto_id" "$copy_id" 999)" '{"moved":1}'
expect "a moved memory is recalled in its new project" "$(./bcell recall --project demo "segreto")" "Segreto"
expect "a moved memory keeps out copies" "$(retain demo "Segreto di un altro progetto.")" '"stored":0,"duplicates":1'

expect "list shows facts, newest first" "$(./bcell list --project facts | json '[h["text"][-5:] for h in x]')" "['0,84.', 'lina.', '0,80.']"
expect "list --kind turn --limit" "$(./bcell list --kind turn --limit 1 | json 'len(x), x[0]["kind"]')" "(1, 'turn')"
expect "browse without a terminal" "$(./bcell browse 2>&1 </dev/null | cat)" "needs a terminal"

retain loop "Prima di ogni release va chiesto il parere del reviewer." >/dev/null
sleep 1.1
retain loop --kind turn --source later "User: hai chiesto il parere del reviewer prima della release?

Assistant: Non ancora, lo chiedo adesso." >/dev/null
retain loop --kind turn --source later "User: che tempo fa domani a Perugia, piove?

Assistant: Sole tutto il giorno." >/dev/null
expect "repeats" "$(./bcell repeats --project loop | json '[f["text"][-9:] for f in x["facts"]], [m["text"] for m in x["messages"]]')" "(['reviewer.'], ['hai chiesto il parere del reviewer prima della release?'])"

for i in 1 2 3 4 5 6; do retain busy "Promemoria numero $i, scritto insieme agli altri." >/dev/null & done
wait
expect "concurrent writers" "$(./bcell stats)" '"busy":6'

expect "show" "$(./bcell show "$cat_id")" "Pallina"
expect "forget" "$(./bcell forget "$cat_id")" '{"deleted":1}'
[[ "$(./bcell recall --project demo "gatto Pallina")" != *Pallina* ]] || fail "forget" "still recalled"
echo "ok   forgotten rows stay out of recall"
./bcell show "$cat_id" 2>/dev/null && fail "show" "a forgotten id exits 0"

# Three computers: this one, a second one, and the hub behind a fake ssh.
bin="$BCELL_HOME/bin" hub="$BCELL_HOME/hub-home" mac="$BCELL_HOME/mac-home"
mkdir -p "$bin" "$hub" "$mac" && ln -s "$models" "$mac/models"
cat >"$bin/ssh" <<EOF
#!/usr/bin/env bash
while [[ "\$1" != -- ]]; do shift; done
[[ "\$2" == brain ]] || { echo "ssh: Could not resolve hostname \$2" >&2; exit 255; }
[[ "\${*:3}" == "bcell merge" ]] || exit 1
BCELL_HOME="$hub" exec "$PWD/bcell" merge
EOF
chmod +x "$bin/ssh"
old_path=$PATH PATH="$bin:$PATH"
on_mac() { BCELL_HOME="$mac" ./bcell "$@"; }
expect "sync needs a hub" "$(./bcell sync 2>&1 || true)" "bcell sync HOST"
expect "sync sends everything the first time" "$(./bcell sync brain | json 'x["hub"], x["received"], x["sent"] == '"$(./bcell stats | json 'x["memories"]')")" "('brain', 0, "
expect "another computer gets it" "$(on_mac sync brain >/dev/null; on_mac stats | json 'x["projects"]')" "$(./bcell stats | json 'x["projects"]')"
ask="qual è la soglia del coseno di bcell?"
expect "and recalls the same" "$(BCELL_HOME="$mac" top --project facts "$ask")" "$(top --project facts "$ask")"
on_mac retain --project shared "Il treno di Mario parte alle sette." >/dev/null
for _ in {1..50}; do [[ "$(BCELL_HOME="$hub" ./bcell stats)" == *shared* ]] && break; sleep 0.1; done
expect "a change goes to the hub by itself" "$(BCELL_HOME="$hub" ./bcell list --project shared --limit 1)" "treno"
expect "and comes here with the next sync" "$(./bcell sync | json 'x["received"]') $(./bcell list --project shared --limit 1)" "1 "
expect "a hub that does not answer says why" "$(./bcell sync nowhere 2>&1 || true)" "nowhere did not answer: ssh: Could not resolve"
rm "$BCELL_HOME/hub"
PATH=$old_path

# The copy was made before the second write.
cp "$BCELL_HOME"/backup/bcell-2*.db "$BCELL_HOME/bcell.db"
expect "a restored backup works" "$(top --project demo "come si chiama il micio?") $(./bcell stats)" 'Pallina. {"memories":1'

# Two first writers race to create the database.
rm "$BCELL_HOME"/bcell.db*
retain race "Prima memoria della gara di scrittura." >/dev/null &
retain race "Seconda memoria della gara di scrittura." >/dev/null &
wait
expect "concurrent creation" "$(./bcell stats)" '"memories":2'

repo="$BCELL_HOME/work/Aurora"
mkdir -p "$repo/src" "$BCELL_HOME/work/plain" && git init -q "$repo"
hook() { # session event cwd field value
  python3 -c 'import json, sys; s, e, c, k, v = sys.argv[1:]; print(json.dumps({"session_id": s, "hook_event_name": e, "cwd": c, k: v, "transcript_path": None}))' "$@" | ./bcell hook
}
context() { json 'x["hookSpecificOutput"]["additionalContext"] if x else "nothing"'; }
retain aurora "Il deploy di Aurora si fa il giovedì mattina." >/dev/null
retain other "Il deploy di Zefiro si fa il lunedì mattina." >/dev/null
ask="in che giorno facciamo il deploy di produzione?"
expect "hook: a session without pinned facts starts with nothing" "$(hook s0 SessionStart "$repo/src" source startup)" "{}"
./bcell pin "$(retain aurora "Aurora parla solo inglese." | json 'x["ids"][0]')" "$(retain "" "Mai fare push senza chiedere." | json 'x["ids"][0]')" "$(retain zefiro "Zefiro parla francese." | json 'x["ids"][0]')" >/dev/null
got=$(hook s0 SessionStart "$repo/src" source compact | context)
[[ "$got" == *inglese* && "$got" == *push* && "$got" != *francese* ]] || fail "hook pinned" "$got"
echo "ok   hook: a session starts with its pinned facts and the global ones"
got=$(hook s0 SessionStart "$BCELL_HOME/work/plain" source startup | context)
[[ "$got" == *push* && "$got" != *inglese* ]] || fail "hook pinned outside a repository" "$got"
echo "ok   hook: outside a repository only the global ones"
expect "hook: a short prompt recalls nothing" "$(hook s1 UserPromptSubmit "$repo/src" prompt "ciao" | context)" "nothing"
got=$(hook s1 UserPromptSubmit "$repo/src" prompt "$ask" | context)
expect "hook: the first long prompt gets its project's memories" "$got" "giovedì"
[[ "$got" != *lunedì* ]] || fail "hook project" "a row of other leaked"
expect "hook: the same prompt sent again gets them again" "$(hook s1 UserPromptSubmit "$repo/src" prompt "$ask" | context)" "giovedì"
retain aurora "Il logo di Aurora è un arco viola su fondo scuro." >/dev/null
expect "hook: a later prompt gets a fact clearly about it" "$(hook s1 UserPromptSubmit "$repo/src" prompt "di che colore era il logo di Aurora?" | context)" "arco viola"
expect "hook: the same one sent again too" "$(hook s1 UserPromptSubmit "$repo/src" prompt "di che colore era il logo di Aurora?" | context)" "arco viola"
expect "hook: but never a fact it has seen" "$(hook s1 UserPromptSubmit "$repo/src" prompt "allora rifai il logo di Aurora con quel colore" | context)" "nothing"
expect "hook: nor memories that are only near" "$(hook s1 UserPromptSubmit "$repo/src" prompt "e in che giorno chiudiamo le modifiche al codice?" | context)" "nothing"
expect "hook: outside a repository every project is searched" "$(hook s2 UserPromptSubmit "$BCELL_HOME/work/plain" prompt "$ask" | context)" "lunedì"
expect "hook: the end of a turn answers with JSON" "$(hook s1 Stop "$repo" last_assistant_message "Il mercoledì a mezzogiorno, così resta il pomeriggio per le prove.")" "{}"
expect "hook: the turn is saved in its project" "$(./bcell list --project aurora --kind turn | json 'x[0]["project"], x[0]["source"], x[0]["text"]')" "('aurora', 's1', 'User: e in che giorno chiudiamo le modifiche al codice?"
hook s3 Stop "$repo" last_assistant_message "Una risposta lunga abbastanza da salvare, ma senza la domanda da cui nasce la conversazione." >/dev/null
expect "hook: a turn without its question is not saved" "$(./bcell list --kind turn | json '[h for h in x if h["source"] == "s3"]')" "[]"
hook s4 UserPromptSubmit "$repo" prompt "il deploy usa la password: Tr0ub4dor99 di produzione" >/dev/null
hook s4 Stop "$repo" last_assistant_message "Fatto: ho usato password=Tr0ub4dor99 per entrare e il deploy è partito senza errori." >/dev/null
expect "hook: a turn is saved without its secrets" "$(./bcell list --project aurora --kind turn | json 'x[0]["text"].count("[secret]")')" "2"
if grep -rqa Tr0ub4dor99 "$BCELL_HOME"/bcell.db "$BCELL_HOME/sessions" "$BCELL_HOME/backup"; then fail "secrets" "one is on disk"; fi
echo "ok   no secret is on disk"
status=0; echo "not json" | ./bcell hook 2>/dev/null || status=$?
expect "hook: a failure never blocks the prompt" "$status" "1"

mcp_repo=$(cd "$repo/src" && printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"e2e","version":"1"}}}' \
  '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"retain","arguments":{"text":"Aurora usa PostgreSQL 18."}}}' \
  '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"recall","arguments":{"query":"in che giorno facciamo il deploy?"}}}' | "$OLDPWD/bcell" mcp)
expect "mcp: a fact goes to the repository of the session" "$(./bcell list --project aurora | json '[h["project"] for h in x if "PostgreSQL" in h["text"]]')" "['aurora']"
[[ "$mcp_repo" == *giovedì* && "$mcp_repo" != *lunedì* ]] || fail "mcp project" "$mcp_repo"
echo "ok   mcp: recall searches the repository of the session"

mcp=$(printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"e2e","version":"1"}}}' \
  '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
  '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"retain","arguments":{"text":"Mario preferisce il tè verde.","project":"mcp"}}}' \
  '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"recall","arguments":{"query":"cosa beve Mario?","project":"mcp"}}}' \
  '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"recall","arguments":{"nope":1}}}' | ./bcell mcp)
reply() { grep "\"id\":$1[,}]" <<<"$mcp" | json "$2"; }
expect "mcp tools" "$(reply 2 '[t["name"] for t in x["result"]["tools"]]')" "['recall', 'retain', 'forget']"
expect "mcp retain" "$(reply 3 'x["result"]["content"][0]["text"]')" '"stored":1'
expect "mcp recall" "$(reply 4 'x["result"]["content"][0]["text"]')" "tè verde"
expect "mcp bad arguments" "$(reply 5 'x["result"]["isError"]')" "True"
echo "all passed"
