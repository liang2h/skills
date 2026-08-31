#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: scripts/link-skills-to-project.sh [--bucket <name>]... <target-project>

Link every non-deprecated skill in this repository into:
  <target-project>/.agents/skills/

Pass --bucket more than once to link multiple buckets. If no bucket is given,
all non-deprecated buckets are linked. A deprecated bucket can still be linked
when it is selected explicitly.

Examples:
  scripts/link-skills-to-project.sh --bucket engineering ../my-project
  scripts/link-skills-to-project.sh \
    --bucket engineering \
    --bucket productivity \
    ../my-project

The script is safe to run more than once. It does not replace an existing
file, directory, or symlink that points somewhere else.
EOF
}

selected_buckets=()
target_project_arg=""

add_bucket() {
  local requested="$1"
  local existing

  if [ "${#selected_buckets[@]}" -gt 0 ]; then
    for existing in "${selected_buckets[@]}"; do
      if [ "$existing" = "$requested" ]; then
        return
      fi
    done
  fi

  selected_buckets+=("$requested")
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --bucket)
      if [ "$#" -lt 2 ]; then
        echo "error: --bucket requires a bucket name" >&2
        usage >&2
        exit 2
      fi
      add_bucket "$2"
      shift 2
      ;;
    --*)
      echo "error: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      if [ -n "$target_project_arg" ]; then
        echo "error: only one target project can be provided" >&2
        usage >&2
        exit 2
      fi
      target_project_arg="$1"
      shift
      ;;
  esac
done

if [ -z "$target_project_arg" ]; then
  usage >&2
  exit 2
fi

REPO="$(cd "$(dirname "$0")/.." && pwd -P)"
SKILLS_ROOT="$REPO/skills"

if [ "${#selected_buckets[@]}" -gt 0 ]; then
  for bucket in "${selected_buckets[@]}"; do
    case "$bucket" in
      ""|*/*|.|..)
        echo "error: invalid bucket name: $bucket" >&2
        exit 1
        ;;
    esac

    if [ ! -d "$SKILLS_ROOT/$bucket" ]; then
      echo "error: bucket does not exist: $bucket" >&2
      echo "available buckets:" >&2
      find "$SKILLS_ROOT" -mindepth 1 -maxdepth 1 -type d -exec basename {} \; | sort >&2
      exit 1
    fi
  done
fi

if [ ! -d "$target_project_arg" ]; then
  echo "error: target project is not a directory: $target_project_arg" >&2
  exit 1
fi

TARGET_PROJECT="$(cd "$target_project_arg" && pwd -P)"
DEST="$TARGET_PROJECT/.agents/skills"

names=()
srcs=()

while IFS= read -r -d '' skill_md; do
  src="$(dirname "$skill_md")"
  name="$(basename "$src")"

  for i in "${!names[@]}"; do
    if [ "${names[$i]}" = "$name" ]; then
      echo "error: duplicate skill name '$name':" >&2
      echo "  ${srcs[$i]}" >&2
      echo "  $src" >&2
      exit 1
    fi
  done

  names+=("$name")
  srcs+=("$src")
done < <(
  if [ "${#selected_buckets[@]}" -eq 0 ]; then
    find "$SKILLS_ROOT" \
      -type f \
      -name SKILL.md \
      -not -path '*/node_modules/*' \
      -not -path '*/deprecated/*' \
      -print0
  else
    for bucket in "${selected_buckets[@]}"; do
      find "$SKILLS_ROOT/$bucket" \
        -type f \
        -name SKILL.md \
        -not -path '*/node_modules/*' \
        -print0
    done
  fi
)

if [ "${#names[@]}" -eq 0 ]; then
  echo "error: no skills found under $SKILLS_ROOT" >&2
  exit 1
fi

# Check every destination before changing the target project. This avoids a
# partially linked installation when one skill name is already taken.
for i in "${!names[@]}"; do
  name="${names[$i]}"
  src="${srcs[$i]}"
  target="$DEST/$name"

  if [ -L "$target" ]; then
    if [ "$(readlink "$target")" != "$src" ]; then
      echo "error: refusing to replace symlink: $target" >&2
      echo "  current target: $(readlink "$target")" >&2
      echo "  requested target: $src" >&2
      exit 1
    fi
  elif [ -e "$target" ]; then
    echo "error: refusing to replace existing path: $target" >&2
    exit 1
  fi
done

mkdir -p "$DEST"

linked=0
unchanged=0

for i in "${!names[@]}"; do
  name="${names[$i]}"
  src="${srcs[$i]}"
  target="$DEST/$name"

  if [ -L "$target" ]; then
    unchanged=$((unchanged + 1))
    continue
  fi

  ln -s "$src" "$target"
  linked=$((linked + 1))
  echo "linked $name -> $src"
done

if [ "${#selected_buckets[@]}" -eq 0 ]; then
  scope="all non-deprecated buckets"
else
  scope="$(IFS=,; echo "${selected_buckets[*]}")"
fi

echo "done: $linked linked, $unchanged unchanged; buckets: $scope ($DEST)"
