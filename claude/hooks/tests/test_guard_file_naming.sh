#!/usr/bin/env bash
# Test harness for ~/.claude/hooks/guard_file_naming.py. Runs against a fake
# $HOME, so nothing real is read or written.
set -uo pipefail

HOOK="$(cd "$(dirname "$0")/.." && pwd)/guard_file_naming.py"
FAKE_HOME=$(mktemp -d)
trap 'rm -rf "$FAKE_HOME"' EXIT
mkdir -p "$FAKE_HOME"/{A/docs,Downloads,Projects/repo,"A/Old Folder"}
touch "$FAKE_HOME/Downloads/Mi Archivo (1).PDF"
pass=0
fail=0

decision() { # payload-json -> none|deny|BAD
  local out
  out=$(printf '%s' "$1" | HOME="$FAKE_HOME" python3 "$HOOK" 2>/dev/null) || { echo BAD; return; }
  [ -z "$out" ] && { echo none; return; }
  jq -r '.hookSpecificOutput.permissionDecision // "BAD"' <<<"$out" 2>/dev/null || echo BAD
}

check() { # expect label got
  if [ "$1" = "$3" ]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    printf 'FAIL [%s] expected=%s got=%s\n' "$2" "$1" "$3"
  fi
}

write() { # expect path
  check "$1" "write $2" "$(decision "$(jq -nc --arg p "$2" '{tool_name:"Write",tool_input:{file_path:$p},cwd:"/tmp"}')")"
}

bash_run() { # expect command [cwd]
  check "$1" "bash $2" "$(decision "$(jq -nc --arg c "$2" --arg d "${3:-$FAKE_HOME}" '{tool_name:"Bash",tool_input:{command:$c},cwd:$d}')")"
}

H=$FAKE_HOME

echo "== pass: valid names in personal folders =="
write none "$H/A/docs/roadmap-terracore.md"
write none "$H/Downloads/extracto-bancolombia-2026-12-09.pdf"
write none "$H/A/fotos/viaje-2/foto-3.jpg"
write none "$H/notas-semana.txt"
write none "$H/backup-config.tar.gz"
write none "$H/A/docs/.hidden-thing"
write none "$H/A/notas"
bash_run none "mkdir -p ~/A/cuisine/recetas-navidad"
bash_run none "mv '$H/Downloads/Mi Archivo (1).PDF' ~/A/docs/mi-archivo.pdf"
bash_run none "touch ~/A/docs/lista-de-compras.md"
bash_run none "rclone copyto x.txt gdrive:codes-bu/2fa-codes/backup-codes-npm.txt"
bash_run none "echo hola > ~/A/docs/nota-rapida.txt"
bash_run none "cp ~/A/docs/x.md ~/A/docs/"

echo "== pass: out of scope (repos, temp, dotfiles, other tools) =="
write none "$H/Projects/repo/src/MyComponent.tsx"
write none "/tmp/Some File.txt"
write none "$H/.config/App Name/Settings.json"
bash_run none "mkdir -p ~/Projects/repo/New_Folder"
bash_run none "mv a.txt B_File.txt" /tmp
bash_run none "rclone copy ~/A/docs gdrive:docs"
bash_run none "ls ~/A/Old\ Folder"
bash_run none "mkdir -p '$H/A/Old Folder/nuevo-archivo'"
check none "edit tool" "$(decision "$(jq -nc --arg p "$H/A/Bad Name.md" '{tool_name:"Edit",tool_input:{file_path:$p},cwd:"/tmp"}')")"
check none "bad json" "$(decision 'not json')"
bash_run none "echo 'unbalanced"

echo "== pass: heredoc bodies are data, not redirects =="
bash_run none "$(printf "git commit -F - <<'EOF'\nfeat(x): y\n\nCo-Authored-By: Claude <noreply@anthropic.com>\nEOF")" "$H/A"
bash_run none "$(printf 'gh pr create --body-file - <<EOF\n- a -> b\n> quoted\nEOF\nmkdir -p ~/A/docs/ok-folder')" "$H/A"
bash_run none "$(printf "cat <<-'END' | wc -l\n\t> x\n\tEND")" "$H/A"

echo "== pass: unresolved variables, cd into a repo =="
bash_run none 'P=/tmp/x; printf hi > $P/rm-commit.txt' "$H/A"
bash_run none 'echo hi > "${OUT}/Bad Name.txt"' "$H/A"
bash_run none 'mv x.txt "$(date +%F)_Report.txt"' "$H/A"
bash_run none "cd ~/Projects/repo && touch New_File.txt" "$H/A"
bash_run none "cd /tmp && mkdir Weird_Dir" "$H/A"

echo "== deny: bad names =="
bash_run deny "cd ~/A/docs && touch Mala_Nota.txt" /tmp
bash_run deny "cd && touch Raiz_Mala.txt" /tmp
bash_run deny "$(printf "cat > ~/A/docs/Mala Nota.txt <<'EOF'\nhola\nEOF")"
bash_run deny "$(printf "cat <<'EOF'\nok\nEOF\nmkdir ~/A/Nueva_Carpeta")"
bash_run deny "$(printf "ls;\n\nmkdir ~/A/Otra_Carpeta")"
write deny "$H/A/docs/Roadmap TerraCore.md"
write deny "$H/A/docs/roadmap_terracore.md"
write deny "$H/A/docs/roadmapTerracore.md"
write deny "$H/A/docs/canción.md"
write deny "$H/A/docs/informe-09-12-2026.pdf"
write deny "$H/A/docs/informe-09-12-26.pdf"
write deny "$H/A/docs/propuesta-final.pdf"
write deny "$H/A/docs/propuesta-copia.pdf"
write deny "$H/A/docs/foto.JPG"
write deny "$H/A/docs/$(printf 'a%.0s' {1..61}).md"
write deny "$H/A/New Folder/ok-name.md"
write deny "$H/Downloads/archivo (1).pdf"
write deny "$H/Notas Sueltas.txt"
bash_run deny "mkdir -p ~/A/Nueva_Carpeta"
bash_run deny "mv x.pdf ~/A/docs/Informe Final.pdf"
bash_run deny "mv '$H/Downloads/Mi Archivo (1).PDF' ~/A/docs/"
bash_run deny "touch ~/Desktop/Nota.txt"
bash_run deny "echo hola > ~/A/docs/Nota.txt"
bash_run deny "cd /tmp && rclone copyto x gdrive:docs/Mi_Doc.pdf"
bash_run deny "cp x.pdf \$HOME/Documents/doc_1.pdf"

echo "== suggestion =="
out=$(jq -nc --arg p "$H/A/docs/Informe Final 09-12-2026 (1).PDF" '{tool_name:"Write",tool_input:{file_path:$p},cwd:"/tmp"}' | HOME="$H" python3 "$HOOK")
check 'informe-2026-12-09-1.pdf' "suggested name" "$(jq -r '.hookSpecificOutput.permissionDecisionReason' <<<"$out" | grep -o 'informe-2026-12-09-1.pdf')"

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
