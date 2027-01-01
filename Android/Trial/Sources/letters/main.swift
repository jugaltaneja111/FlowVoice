import FlowVoiceCore
// Trial only: writes each line in English letters, as the app's setting does, so both scripts can be scored alike.
while let line = readLine() { print(EnglishLetters.convert(line)) }
