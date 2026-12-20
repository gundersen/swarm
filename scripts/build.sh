#!/bin/zsh
# Build Swarm. Usage: scripts/build.sh [sim|ipad|device|mac]
# DERIVED=.build/dd-x keeps parallel builds (several agents at once) apart.
set -e
setopt pipefail
cd "${0:A:h}/.."
# Your device and simulator, from .env.
[[ -f .env ]] && { set -a; . ./.env; set +a }
simulator=${SWARM_SIMULATOR:-iPhone 18 Pro}
dd=${DERIVED:-.build/dd}
# The host tools (host/SwarmTools), universal, into the app as plain files HostKit uploads to macOS
# hosts. Gzipped, so the iOS app carries no macOS executable, with each binary's SHA-256 so a host
# that has it gets no upload. Before xcodegen, so the project lists them.
tools=Swarm/Resources/HostTools
swift build --package-path host/SwarmTools -c release --arch arm64 --arch x86_64 -q 2>&1 | { grep -v 'x86_64 architecture is deprecated' || true; }
bin=$(swift build --package-path host/SwarmTools -c release --arch arm64 --arch x86_64 --show-bin-path)
mkdir -p $tools
for t in swarm swarm-push; do
  gzip -9nc "$bin/$t" > "$tools/$t.gz.new"
  cmp -s "$tools/$t.gz.new" "$tools/$t.gz" && rm "$tools/$t.gz.new" || mv "$tools/$t.gz.new" "$tools/$t.gz"
  shasum -a 256 "$bin/$t" | cut -d ' ' -f 1 > "$tools/$t.sha256"
done
# xcodegen rewrites the project file: one at a time.
mkdir -p .build
until mkdir .build/xcodegen.lock 2>/dev/null; do sleep 0.3; done
# Released before any failure exits: under set -e, a failing command ends the script
# without running an `always` block, which left the lock behind for every later build.
scripts/fonts.sh && xcodegen generate -q && generated=0 || generated=$?
rmdir .build/xcodegen.lock
(( generated == 0 )) || exit $generated
. scripts/packages.sh
case ${1:-sim} in
  sim)    dest="platform=iOS Simulator,name=$simulator" ;;
  ipad)   dest="platform=iOS Simulator,name=${SWARM_IPAD_SIMULATOR:-iPad Pro 13-inch (M5)}" ;;
  # A UDID, or the device's name.
  device) device=${SWARM_DEVICE:?set SWARM_DEVICE in .env to your iPhone or iPad}
          [[ $device =~ '^[0-9A-Fa-f-]{20,}$' ]] && dest="platform=iOS,id=$device" || dest="platform=iOS,name=$device" ;;
  mac)    dest='platform=macOS'; scheme=SwarmMac ;;
  *)      dest="platform=iOS Simulator,id=$1" ;;
esac
# The build number: when HEAD was committed, in UTC, as yymmdd.HHMM. It goes up with every
# commit, a squashed or rebased one too, since that gets a new time, and dates the one built.
build=$(TZ=UTC git log -1 --format=%cd --date=format-local:%y%m%d.%H%M)
xcodebuild -project Swarm.xcodeproj -scheme "${scheme:-Swarm}" -destination "$dest" \
  CURRENT_PROJECT_VERSION=$build \
  -clonedSourcePackagesDirPath .build/spm -derivedDataPath "$dd" $locked \
  -skipPackagePluginValidation -skipMacroValidation -allowProvisioningUpdates build 2>&1 \
  | grep -E "^/.*error:.*|^xcodebuild: error:|Unable to find a destination|BUILD (SUCCEEDED|FAILED)" | grep -v "SPMCustomBuildCommand" | sort -u
