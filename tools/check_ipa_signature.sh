#!/usr/bin/env bash
# EN: Prove who signed an iPhone app file, before it is uploaded. The app ID is permanent
#     after the first upload, so a file signed by a personal Apple team, or carrying
#     another ID, must never reach Apple. Reads the file only; changes and sends nothing.
#     Usage: tools/check_ipa_signature.sh <file.ipa>
# FR: Prouver qui a signé un fichier d'appli iPhone, avant son envoi. L'identifiant d'appli
#     est permanent dès le premier envoi : un fichier signé par une équipe Apple
#     personnelle, ou portant un autre identifiant, ne doit jamais parvenir à Apple.
#     Lit seulement le fichier ; ne modifie et n'envoie rien.
#     Usage : tools/check_ipa_signature.sh <fichier.ipa>
set -euo pipefail
team="HVH9622S8D" # teagarden.net LLC
app_id="net.teagarden.senalovira"
ipa="${1:-}"
[[ -f "$ipa" ]] || { echo "usage: $0 <file.ipa>" >&2; exit 2; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
unzip -q "$ipa" 'Payload/*' -d "$work" || { echo "FAIL cannot open $ipa" >&2; exit 1; }
apps=("$work"/Payload/*.app)
[[ ${#apps[@]} -eq 1 && -d "${apps[0]}" ]] || { echo "FAIL expected one app inside $ipa" >&2; exit 1; }
app="${apps[0]}"

failed=0
expect() { # EN: label, wanted, found. FR: libellé, valeur attendue, valeur trouvée.
  if [[ "$2" == "$3" ]]; then echo "ok   $1: ${3:-none}"; else
    echo "FAIL $1: found '${3:-nothing}', expected '${2:-none}'" >&2; failed=1; fi
}

# EN: The signature itself: intact, and made by the organization.
# FR: La signature elle-même : intacte, et faite par l'organisation.
if codesign --verify --deep --strict "$app" 2>"$work/verify"; then echo "ok   signature intact"; else
  echo "FAIL the signature is not valid: $(tail -1 "$work/verify")" >&2; failed=1; fi
expect "signing team" "$team" "$(codesign -dvv "$app" 2>&1 | sed -n 's/^TeamIdentifier=//p')"

# EN: The permission slip Apple issued for it. An App Store one lists no devices and does
#     not allow debugging; a personal team can only get the other kind.
# FR: L'autorisation délivrée par Apple. Celle de l'App Store ne liste aucun appareil et
#     interdit le débogage ; une équipe personnelle ne peut obtenir que l'autre sorte.
profile="$work/profile.plist"
value() { plutil -extract "$1" raw -o - "$profile" 2>/dev/null || true; }
if security cms -D -i "$app/embedded.mobileprovision" >"$profile" 2>/dev/null; then
  expect "profile team" "$team" "$(value TeamIdentifier.0)"
  expect "profile app ID" "$team.$app_id" "$(value Entitlements.application-identifier)"
  expect "debugging allowed" "false" "$(value Entitlements.get-task-allow)"
  expect "listed devices" "" "$(value ProvisionedDevices)"
  echo "     team name: $(value TeamName)"
else
  echo "FAIL no readable provisioning profile in the app" >&2; failed=1
fi
expect "app ID" "$app_id" "$(plutil -extract CFBundleIdentifier raw -o - "$app/Info.plist" 2>/dev/null || true)"

if [[ "$failed" == 0 ]]; then echo "Signed by the teagarden.net organization."; else
  echo "DO NOT UPLOAD $ipa" >&2; fi
exit "$failed"
