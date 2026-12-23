#!/bin/bash
set -uxo pipefail
mkdir -p out
shot() { screencapture -x "out/$1.png"; }
sw_vers; system_profiler SPDisplaysDataType | grep -i resol
xcrun swiftc -o drive ci/live/drive.swift || exit 1
swift build --package-path apps/macos || exit 1
HOMEBREW_NO_AUTO_UPDATE=1 brew install -q go; go build -o ufb-live ./cmd/ufb || exit 1
./ufb-live serve -site "" -dir "$PWD/received" -port 57711 & 
sleep 2
osascript -e 'tell application "System Events" to get name of every process whose background only is false'
printf 'Invoice 1042\n\nTotal: 12.00\nStatus: could not save\n' > sample.txt
open -a TextEdit sample.txt; sleep 5
apps/macos/.build/debug/Feedback -UFBPort 57711 > out/app.log 2>&1 & app=$!
sleep 5; shot 00-launch
osascript -e 'tell application "TextEdit" to activate'
osascript -e 'tell application "System Events" to tell process "TextEdit" to set position of window 1 to {120, 80}'
osascript -e 'tell application "System Events" to tell process "TextEdit" to set size of window 1 to {620, 380}'
sleep 1
icon() { osascript -e 'tell application "System Events" to tell process "Feedback" to get {position, size} of menu bar item 1 of menu bar 2' 2>/dev/null || osascript -e 'tell application "System Events" to tell process "Feedback" to get {position, size} of menu bar item 1 of menu bar 1'; }
at() { icon | tr -d ' ' | awk -F, '{print $1+$3/2, $2+$4/2}'; }
icon; at
./drive hotkey; sleep 3; shot 01-open
./drive type "The total is wrong."; ./drive move 300 200; sleep 1; shot 02-typed
./drive click 300 200; sleep 2; ./drive drag 700 150 900 400; sleep 2; shot 03-pictures
./drive send; sleep 1.2; shot 05-sending; sleep 1; shot 06-sent; sleep 3
find received -type f | head -20
./drive hotkey; sleep 2; ./drive type "Second draft"; sleep 1; ./drive esc; sleep 2; shot 07-draft-kept
osascript -e 'tell application "System Events" to get name of first process whose frontmost is true'
read x y <<< "$(at)"; ./drive click $x $y; sleep 1; shot 08-menu; ./drive esc; sleep 1
./drive hotkey; sleep 3; shot 09-empty; ./drive optclick 300 200; sleep 3; shot 10-recording
read x y <<< "$(at)"; ./drive click $x $y; sleep 5; shot 11-recorded
./drive type "With a recording"; ./drive send; sleep 3; shot 12-sent-recording
find received -type f | head -20
./drive hotkey; sleep 3; ./drive type "Leaving"; osascript -e 'tell application "Finder" to activate'; sleep 2; shot 13-switched-app
read x y <<< "$(at)"; ./drive right $x $y; sleep 1; shot 14-right; ./drive esc
./drive hotkey; sleep 3; ./drive type "Round"; sleep 1; ./drive click 715 658; sleep 3; osascript -e 'tell application "System Events" to get {name, name of window 1} of first process whose frontmost is true'; ./drive type " trip"; sleep 1; shot 15-full
./drive click 764 92; sleep 3; ./drive type "!"; sleep 1; shot 16-back; ./drive send; sleep 4
echo MESSAGES; sleep 1; for f in received/*/report/feedback.md; do echo "[$(tail -n 1 $f)]"; done; sleep 1
kill -0 $app && echo ALIVE
ls ~/Library/Logs/DiagnosticReports; cat out/app.log
cp -R received out/received
kill $app; sleep 2
swift test --package-path apps/macos --filter 'MessageDocumentTests|QuickFeedbackTests' 2>&1 | grep -E "error:|Executed|failed" ; echo "TESTS ${PIPESTATUS[0]}"
