#!/bin/sh
# Install only the selected adapters. Keep credentials and backups outside Git.
set -eu
umask 077
cd "$(dirname "$0")"
apply=no
if [ "${1-}" = --apply ]; then apply=yes; shift; fi
if [ "$#" = 0 ]; then
    echo "Usage: ./install.sh [--apply] claude codex pi agy gemini grok opencode vibe omp dsh qwen"
    exit 2
fi
command -v jq >/dev/null || { echo "Install jq first." >&2; exit 1; }
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
backup=
binary="$HOME/.local/bin/amem"
if [ "$apply" = yes ] && [ ! -x "$binary" ]; then echo "Run make install first." >&2; exit 1; fi

prepare() {
    dest="$HOME/$1"
    if [ -L "$dest" ]; then echo "Refusing to overwrite symlink $1" >&2; exit 1; fi
    if [ -e "$dest" ]; then cat "$dest"; fi > "$scratch/old"
}
apply_change() {
    cmp -s "$scratch/old" "$scratch/new" && return 0
    rel=${dest#"$HOME/"}
    echo "Update $rel"
    if [ "$apply" != yes ]; then return 0; fi
    if [ -z "$backup" ]; then
        mkdir -p "$HOME/.local/share/amem/backups"
        backup=$(mktemp -d "$HOME/.local/share/amem/backups/settings-XXXXXXXX")
        echo "Backup $backup"
    fi
    if [ -e "$dest" ]; then
        cmp -s "$dest" "$scratch/old" || { echo "File changed during installation." >&2; exit 1; }
        mkdir -p "$backup/$(dirname "$rel")"
        if [ ! -e "$backup/$rel" ] && ! grep -Fxqs "$rel" "$backup/new-files.txt"; then
            cp -p "$dest" "$backup/$rel"
        fi
    else
        printf '%s\n' "$rel" >> "$backup/new-files.txt"
    fi
    mkdir -p "$(dirname "$dest")"
    next=$(mktemp "$dest.amem-XXXXXX")
    cat "$scratch/new" > "$next"
    mv "$next" "$dest"
}
rules() {
    prepare "$1"
    case "$agent" in
        agy|gemini|claude) cat adapters/rules.md > "$scratch/rules" ;;
        *) sed "s/amem add '/amem add --from $agent '/" adapters/rules.md > "$scratch/rules" ;;
    esac
    awk -v file="$scratch/rules" '
        function block() { while ((getline line < file)>0) print line; close(file) }
        /^<!-- amem -->$/ { if (seen++) exit 2; inside=1; block(); next }
        /^<!-- \/amem -->$/ { if (!inside) exit 2; inside=0; next }
        !inside { print }
        END { if (inside) exit 2; if (!seen) { if (NR) print ""; block() } }
    ' "$scratch/old" > "$scratch/new"
    apply_change
}
copy_adapter() {
    prepare "$1"
    cp "$2" "$scratch/new"
    apply_change
}
json_hooks() {
    prepare "$1"
    if [ ! -s "$scratch/old" ]; then echo '{}' > "$scratch/input"; else cp "$scratch/old" "$scratch/input"; fi
    jq -e --arg binary "$binary" --arg agent "$agent" '
        if type!="object" then error("Expected settings object") else . end |
        (if ($binary|test("^[A-Za-z0-9_./+-]+$")) then $binary else ($binary|@sh) end) as $path |
        ($path+" hook "+$agent) as $cmd |
        {type:"command",command:$cmd,timeout:(if $agent=="gemini" or $agent=="qwen" then 6000 else 6 end)} as $h |
        if $agent=="agy" then .amem={PreInvocation:[$h],Stop:[$h]}
        else
          (if $agent=="claude" then .autoMemoryEnabled=false
           elif $agent=="qwen" then .memory.enableManagedAutoMemory=false | .memory.enableManagedAutoDream=false |
             .memory.enableTeamMemory=false | .memory.enableTeamMemorySync=false
           elif $agent=="gemini" then .experimental.autoMemory=false
           else . end) |
          (if $agent=="gemini" then ["BeforeAgent","AfterAgent"] else
            ["UserPromptSubmit","SubagentStart","Stop","SubagentStop"] end) as $events |
          reduce $events[] as $event (.;
            if any(.hooks[$event][]?.hooks[]?; .command==$cmd) then .
            else .hooks[$event] += [{hooks:[$h]}] end)
        end
    ' "$scratch/input" > "$scratch/new"
    if [ -s "$scratch/old" ] && jq -e -s '.[0]==.[1]' "$scratch/old" "$scratch/new" >/dev/null; then return; fi
    apply_change
}
# Change simple boolean flags in conventional TOML tables. Refuse ambiguous formats.
flags() {
    prepare "$1"
    awk -v table="$2" -v values="$3" '
        BEGIN { count=split(values,pairs," "); for(i=1;i<=count;i++){split(pairs[i],p,"="); key[i]=p[1]; val[i]=p[2]} }
        function missing() { for(i=1;i<=count;i++) if (!found[i]) print key[i]" = "val[i] }
        /^[[:space:]]*\[/ {
            if (active) missing()
            active=($0 ~ "^[[:space:]]*\\[" table "\\][[:space:]]*(#.*)?$")
            if (active && seen++) exit 2
        }
        active {
            for(i=1;i<=count;i++) if($0 ~ "^[[:space:]]*"key[i]"[[:space:]]*=") {
                if (found[i]++ || $0 !~ /=[[:space:]]*(true|false)[[:space:]]*(#.*)?$/) exit 2
                sub(/true|false/,val[i])
            }
        }
        {print}
        END { if(!seen) {if(NR)print ""; print "["table"]"}; if (!seen || active) missing() }
    ' "$scratch/old" > "$scratch/new"
    apply_change
}
for agent do
    case "$agent" in
        codex)
            if [ -f "$HOME/.codex/AGENTS.override.md" ]; then rules .codex/AGENTS.override.md; else rules .codex/AGENTS.md; fi
            flags .codex/config.toml features "hooks=true memories=false external_agent_memory_import=false"
            flags .codex/config.toml memories "generate_memories=false use_memories=false"
            json_hooks .codex/hooks.json
            echo "Review amem commands in Codex /hooks before use."
            ;;
        claude) rules .claude/CLAUDE.md; json_hooks .claude/settings.json ;;
        pi)
            if [ -f "$HOME/.pi/agent/AGENTS.override.md" ]; then rules .pi/agent/AGENTS.override.md; else rules .pi/agent/AGENTS.md; fi
            copy_adapter .pi/agent/extensions/amem.ts adapters/pi.ts ;;
        agy) rules .gemini/GEMINI.md; json_hooks .gemini/config/hooks.json ;;
        gemini) rules .gemini/GEMINI.md; json_hooks .gemini/settings.json ;;
        grok)
            rules .grok/rules/amem.md
            flags .grok/config.toml memory_v2 "enabled=false"
            if ! grep -qs 'amem hook claude' "$HOME/.claude/settings.json"; then json_hooks .grok/hooks/amem.json; fi ;;
        opencode) rules .config/opencode/AGENTS.md; copy_adapter .config/opencode/plugins/amem.js adapters/opencode.js ;;
        vibe)
            rules .vibe/AGENTS.md
            prepare .vibe/hooks.toml
            if ! grep -q '^name = "amem-recall"' "$scratch/old"; then
                { cat "$scratch/old"; printf '\n'; cat adapters/vibe.toml; } > "$scratch/new"
                apply_change
            fi ;;
        omp) rules .omp/agent/AGENTS.md; copy_adapter .omp/agent/extensions/amem.ts adapters/omp.ts ;;
        qwen) rules .qwen/QWEN.md; json_hooks .qwen/settings.json ;;
        dsh) rules .dsh/AGENTS.md ;;
        *) echo "Unknown agent $agent" >&2; exit 2 ;;
    esac
done
if [ "$apply" = no ]; then echo "Preview only. Use --apply to install."; fi
