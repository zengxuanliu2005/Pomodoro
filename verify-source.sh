#!/bin/zsh -f
# Fail closed. No network operations or Git writes.
set -eu
cd "${0:A:h}"
export LC_ALL=C
manifest=PublicFiles.txt
[[ -f "$manifest" && ! -L "$manifest" ]]
actual() {
  find . \( -path './.build' -o -path './.git' \) -prune -o \( -type f -o -type l \) -print |
    sed 's|^\./||' | sort
}
diff -u "$manifest" <(actual)
while IFS= read -r file;do
  [[ "$file" != /* && "$file" != *..* && -f "$file" && ! -L "$file" ]]
  if grep -aEq 'sk-[a-zA-Z0-9_-]{20,}|[/]Users[/][^/[:space:]]+/|[/]private/var/folders/|BEGIN [A-Z ]*PRIVATE KEY|Bearer [A-Za-z0-9_=-]{20,}' "$file";then
    echo "请检查疑似私密内容的文件 $file" >&2
    exit 1
  fi
done < "$manifest"
if [[ -d .git ]];then
  diff -u "$manifest" <(git ls-files | sort)
  git diff --quiet && git diff --cached --quiet || { echo '请核对未提交的改动。' >&2; exit 1; }
fi
echo '已核对白名单和常见敏感信息模式。发布前还需人工复核内容和 Git 历史。'
