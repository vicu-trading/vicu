set -eu
cd "$(git rev-parse --show-toplevel)"
interaction='sensoryFeedback|SensoryFeedback|UI[A-Za-z]*FeedbackGenerator|CHHaptic|playInputClick|kSystemSoundID'
audio='AudioServices[A-Z]|SystemSoundID|AVAudio[A-Z]|AVPlayer|AVQueuePlayer|NSDataAsset[(]name: *"(Tick|Latch|Glass|Knock)"'
imports='import[[:space:]]+((class|struct|func|enum|protocol)[[:space:]]+)?(CoreHaptics|AudioToolbox|AVFAudio|AVFoundation|AVKit)'
internals='FeedbackEngine[[:space:]]*[(]|FeedbackCatalog[.]|FeedbackSound[.]|"(Tick|Latch|Glass|Knock)([.]wav)?"'
if git grep --untracked -nE "$interaction|$audio|$imports|$internals" -- '*.swift' ':!DesignSystem/Feedback/**' ':!vicuTests/**'; then
    printf '%s\n' "Route interaction sounds and haptics through AppFeedback." >&2
    exit 1
else
    status=$?
    if [ "$status" -ne 1 ]; then exit "$status"; fi
fi
project=vicu.xcodeproj/project.pbxproj
for sound in $(sed -nE 's/^    case [a-z]+ = "([A-Za-z]+)"$/\1/p' DesignSystem/Feedback/FeedbackCatalog.swift); do
    test -s "Resources/Sounds/$sound.wav" || { printf '%s\n' "Missing Resources/Sounds/$sound.wav" >&2; exit 1; }
    reference=$(sed -nE "s|^[[:space:]]*([A-F0-9]{24}) .*path = \"?Resources/Sounds/$sound[.]wav\"?;.*|\1|p" "$project")
    build=$(sed -nE "s|^[[:space:]]*([A-F0-9]{24}) .*isa = PBXBuildFile; fileRef = ${reference:-none}[ ;].*|\1|p" "$project")
    if [ -z "$build" ] || ! awk '/Begin PBXResourcesBuildPhase/,/End PBXResourcesBuildPhase/' "$project" | grep -q "$build"; then
        printf '%s\n' "Add $sound.wav to the app target resources." >&2
        exit 1
    fi
done
