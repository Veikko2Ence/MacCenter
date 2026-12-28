# Public certificate fingerprint only. Keep the signing key in the login keychain.
readonly release_identity=1B5E09BF23AF1FBE47A679339FBE92B1355EFE52

verify_release_signature() {
  local requirement="identifier \"local.kirill.MacCenter\" and certificate leaf = H\"$release_identity\""
  codesign --verify --strict --all-architectures --verbose -R="$requirement" "$1"
}
