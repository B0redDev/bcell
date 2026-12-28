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

expect "--min-words skips a shorter query" "$(./bcell recall --project demo --min-words 3 "e il gatto Pallina?")" "null"
expect "--min-words keeps a long enough query" "$(top --project demo --min-words 3 "il gatto Pallina di Mario")" "Pallina"

old_id=$(retain facts "La soglia del coseno di bcell è 0,80." | json 'x["ids"][0]')
retain facts "Il gatto di Mario si chiama Pallina." >/dev/null
retain facts --kind turn "User: qual è la soglia del coseno di bcell? Assistant: la soglia è 0,80." >/dev/null
new=$(retain facts "La soglia del coseno di bcell ora è 0,84.")
[[ "$(json '[h["id"] for h in x["similar"]]' <<<"$new")" == "[$old_id]" ]] || fail "similar facts" "$new"
echo "ok   a new fact names only the one it may replace"
expect "facts come before turns" "$(./bcell recall --project facts "qual è la soglia del coseno di bcell?" | json '[h["kind"] for h in x][-1] + x[0]["kind"]')" "turnfact"

expect "same text twice" "$(retain demo "Il gatto di Mario si chiama Pallina.")" '"stored":0,"duplicates":1'

segreto_id=$(./bcell recall --project other "segreto" | json 'x[0]["id"]')
copy_id=$(retain other "Il gatto di Mario si chiama Pallina." | json 'x["ids"][0]')
expect "move, except a text already there" "$(./bcell move --project demo "$segreto_id" "$copy_id" 999)" '{"moved":1}'
expect "a moved memory is recalled in its new project" "$(./bcell recall --project demo "segreto")" "Segreto"
expect "a moved memory keeps out copies" "$(retain demo "Segreto di un altro progetto.")" '"stored":0,"duplicates":1'

expect "list shows facts, newest first" "$(./bcell list --project facts | json '[h["text"][-5:] for h in x]')" "['0,84.', 'lina.', '0,80.']"
expect "list --kind turn --limit" "$(./bcell list --kind turn --limit 1 | json 'len(x), x[0]["kind"]')" "(1, 'turn')"
expect "browse without a terminal" "$(./bcell browse 2>&1 </dev/null | cat)" "needs a terminal"

for i in 1 2 3 4 5 6; do retain busy "Promemoria numero $i, scritto insieme agli altri." >/dev/null & done
wait
expect "concurrent writers" "$(./bcell stats)" '"busy":6'

expect "show" "$(./bcell show "$cat_id")" "Pallina"
expect "forget" "$(./bcell forget "$cat_id")" '{"deleted":1}'
[[ "$(./bcell recall --project demo "gatto Pallina")" != *Pallina* ]] || fail "forget" "still recalled"
echo "ok   forgotten rows stay out of recall"
./bcell show "$cat_id" 2>/dev/null && fail "show" "a forgotten id exits 0"

# The copy was made before the second write.
cp "$BCELL_HOME"/backup/bcell-2*.db "$BCELL_HOME/bcell.db"
expect "a restored backup works" "$(top --project demo "come si chiama il micio?") $(./bcell stats)" 'Pallina. {"memories":1'

# Two first writers race to create the database.
rm "$BCELL_HOME"/bcell.db*
retain race "Prima memoria della gara di scrittura." >/dev/null &
retain race "Seconda memoria della gara di scrittura." >/dev/null &
wait
expect "concurrent creation" "$(./bcell stats)" '"memories":2'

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
