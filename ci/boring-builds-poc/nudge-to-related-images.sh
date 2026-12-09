#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."

nudge_file=${1:?Supply the automatically maintained release-nudge file}
template_file=${2:?Supply the human-maintained related-images template}
output_file=${3:?Supply the related-images output path}
module_definition=${4:?Supply the PlatformModuleDefinition path}

digest_pattern='^[a-z0-9.:-]+/[a-z0-9._/-]+@sha256:[a-f0-9]{64}$'
module_names_file="$output_file.module-names"
template_names_file="$output_file.template-names"
tmp_file="$output_file.tmp"

cleanup() {
    rm -f "$module_names_file" "$template_names_file" "$tmp_file"
}
trap cleanup EXIT

# Validate every automatically maintained value, without imposing a
# module-specific key set. The human-maintained related-images template owns
# which names this module expects.
jq -er --arg pattern "$digest_pattern" '
  if type != "object" then
    error("release-nudge must be a mapping")
  elif any(.[]; type != "string") then
    error("release-nudge image values must be strings")
  elif any(.[]; test($pattern) | not) then
    error("all release-nudge images must be pinned by @sha256 digests")
  else
    .
  end
' "$nudge_file" >/dev/null

# The definition and template are deliberately checked together so adding an
# image to one without the other fails before cluster provisioning.
awk '
  /^  relatedImages:[[:space:]]*$/ { in_related=1; next }
  in_related && /^  [^ -]/ { in_related=0 }
  in_related && $1 == "-" { print $2 }
' "$module_definition" | sort > "$module_names_file"
jq -er '.relatedImages[].name' "$template_file" | sort > "$template_names_file"
if ! diff -u "$module_names_file" "$template_names_file"; then
    echo "related-images names must match module.yaml spec.relatedImages" >&2
    exit 1
fi

mkdir -p "$(dirname "$output_file")"

# Preserve the template's names and ordering, filling each value from the
# matching release-nudge key. Missing keys fail closed.
jq -er --slurpfile nudge "$nudge_file" --arg pattern "$digest_pattern" '
  if type != "object" or (.relatedImages | type) != "array" then
    error("related-images template must contain a relatedImages array")
  elif any(.relatedImages[]; (.name | type) != "string") then
    error("related-images entries must contain string name fields")
  elif any(.relatedImages[]; .name == "") then
    error("related-images names must not be empty")
  elif ([.relatedImages[].name] | length) != ([.relatedImages[].name] | unique | length) then
    error("related-images names must be unique")
  elif any(.relatedImages[]; ($nudge[0][.name] // null) == null) then
    error("a related-images name is missing from release-nudge")
  else
    .relatedImages |= map(.value = $nudge[0][.name])
  end
  | if any(.relatedImages[]; .value | test($pattern) | not) then
      error("all related image values must be pinned by @sha256 digests")
    else
      .
    end
' "$template_file" > "$tmp_file"

mv "$tmp_file" "$output_file"
