#!/bin/sh
# Offline end-to-end checks using an isolated HOME. Never use the real notebook.
set -eu
umask 077
bin="$PWD/amem"
model="$HOME/.local/share/amem/model"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
HOME="$dir"
export HOME
unset AMEM_OFF AMEM_LOCAL_ONLY GROK_HOOK_EVENT
mkdir -p "$HOME/Work/demo" "$HOME/Work/other" "$HOME/.local/share/amem" "$HOME/.config/amem"
cd "$HOME/Work/demo"
test "$("$bin" scope)" = project:demo
id=$("$bin" add --from pi "Automobiles need gasoline and a working engine to drive.")
test "$("$bin" add --from pi "Automobiles need gasoline and a working engine to drive.")" = "$id"
"$bin" add --global "Use metric units." >/dev/null
"$bin" search 'engine' | grep -q "$id"
"$bin" search 'engine" OR *' | grep -q "$id"
if "$bin" add "password: example" 2>/dev/null; then exit 1; fi
if "$bin" search --semantic 'drive' 2>/dev/null; then exit 1; fi
cd ../other
test -z "$("$bin" search engine)"
"$bin" search --all engine | grep -q "project:demo"
"$bin" context | grep -q metric
if "$bin" forget "$id" 2>/dev/null; then exit 1; fi
"$bin" add 'Sourdough bread needs flour and water.' >/dev/null
cd ../demo
for name in pi codex claude grok opencode omp qwen; do
    echo '{"hook_event_name":"UserPromptSubmit","prompt":"engine"}' | "$bin" hook "$name" | grep -q "$id"
done
echo '{"hookEventName":"PreInvocation"}' | "$bin" hook agy | grep -q injectSteps
echo '{"hook_event_name":"pre_agent"}' | "$bin" hook vibe | grep -q additional_context
echo '{"hook_event_name":"post_agent","response_text":"Repaired the turbine mounting and validated clearance."}' | "$bin" hook vibe
"$bin" search turbine | grep -q "vibe@"
echo '{"hook_event_name":"BeforeAgent"}' | "$bin" hook gemini | grep -q additionalContext
echo '{"hook_event_name":"SubagentStop","last_assistant_message":"The steering system has been completely redesigned.\\n~~~\\nskipblock"}' | "$bin" hook claude
"$bin" search steering | grep -q "handoff"
test -z "$("$bin" search skipblock)"
echo '{"hook_event_name":"Stop","last_assistant_message":"This is a very long message containing a password: example"}' | "$bin" hook codex
test -z "$("$bin" search password)"
echo '{"exclude":["project:demo"]}' > "$HOME/.config/amem/config.json"
test -z "$(echo '{"hook_event_name":"UserPromptSubmit"}' | "$bin" hook pi)"
if echo '{"peer":"","received":0,"rows":[]}' | "$bin" exchange | grep -q 'engine'; then exit 1; fi
echo '{"peer":"","received":0,"rows":[]}' | "$bin" exchange | grep -q 'metric'
echo '{}' > "$HOME/.config/amem/config.json"
test -z "$(echo '{"hook_event_name":"UserPromptSubmit"}' | AMEM_OFF=1 "$bin" hook pi)"
log="$dir/.gemini/antigravity-cli/brain/sample/.system_generated/logs/transcript.jsonl"
mkdir -p "$(dirname "$log")"
echo '{"type":"PLANNER_RESPONSE","status":"DONE","thinking":"privatecanary","content":"The gearshift design passed all acceptance checks."}' > "$log"
printf '{"hookEventName":"Stop","fullyIdle":true,"conversationId":"sample","transcriptPath":"%s"}' "$log" | "$bin" hook agy
"$bin" search gearshift | grep -q handoff
test -z "$("$bin" search privatecanary)"
row='"uid":"0123456789abcdef0123456789abcdef","stamp":123,"scope":"project:demo","host":"test","source":"pi"'
send() {
    printf '{"peer":"","received":0,"rows":[{"seq":1,%s,"kind":"%s","body":"%s"}]}\n' "$row" "$1" "$2" | "$bin" exchange
}
send note "password: sample" | grep -q '"count":0'
send note "tire pressure" | grep -q '"count":1'
send note "tire pressure" | grep -q '"count":0'
"$bin" search pressure | grep -q tire
send deleted '' | grep -q '"count":1'
send note "tire pressure" | grep -q '"count":0'
test -z "$("$bin" search pressure)"
echo 'Storage, scoping, filters, hooks and exchange passed'
if [ -f "$model/model.safetensors" ]; then
    ln -s "$model" "$HOME/.local/share/amem/model"
    "$bin" index
    "$bin" search --semantic --all -n 1 'car fuel' | grep -q "$id"
    "$bin" search 'car fuel' | grep -q "$id"
    echo 'Semantic and hybrid search passed'
fi
"$bin" forget "$id"
test -z "$("$bin" search --keyword engine)"
"$bin" status | grep -q 'note 2'
echo 'Deletion passed'
cfg="$HOME/.config/amem/config.json"
printf '%s\n' '{"jev":{"classify":true,"rerank":true,"key_file":"absent.key"}}' > "$cfg"
"$bin" status | grep -q 'Jev handoffs on, search reranking on'
AMEM_LOCAL_ONLY=1 "$bin" status | grep -q 'Jev handoffs off, search reranking off'
if "$bin" jev-check 2>"$dir/error"; then exit 1; fi
grep -q JevKeyFile "$dir/error"
echo '{"hook_event_name":"Stop","last_assistant_message":"The gearshift and steering wheel passed a second test."}' | "$bin" hook qwen
"$bin" search gearshift | grep -q 'qwen@'
"$bin" search -n 1 gearshift > "$dir/ranked"
AMEM_LOCAL_ONLY=1 "$bin" search -n 1 gearshift > "$dir/local"
cmp "$dir/ranked" "$dir/local"
touch "$HOME/absent.key"
chmod 644 "$HOME/absent.key"
if "$bin" jev-check 2>"$dir/error"; then exit 1; fi
grep -q JevKeyPermissions "$dir/error"
echo 'Optional Jev settings, key permissions and local fallback passed'
