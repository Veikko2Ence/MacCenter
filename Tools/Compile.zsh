# All callers run from the project root.
maccenter_swiftc() {
  local cpu=$1 minimum
  shift
  minimum=$(plutil -extract LSMinimumSystemVersion raw Info.plist)
  swiftc -target "$cpu-apple-macosx$minimum" -import-objc-header Sources/AudioAtomic.h "$@"
}
