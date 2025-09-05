#!/usr/bin/env bash
set -euo pipefail

# --- Env vars ---
for f in "$HOME/.env" ".env"; do
  if [[ -f "$f" ]]; then
    set +u;
    set -a;
    source "$f"
    set +a;
    set +u;
    break
  fi
done

OPENAI_KEY="${OPENAI_API_KEY:-}"
ELEVEN_KEY="${ELEVENLABS_API_KEY:-}"
VOICE_ID="${ELEVENLABS_VOICE_ID:-}"

# --- Hook JSON ---
HOOK_JSON=$(cat)
TRANSCRIPT=$(jq -r '.transcript_path // empty' <<<"$HOOK_JSON")
echo "Transcript path: ${TRANSCRIPT:-MISSING}"


# HOOK_DATA=""

# if [[ ! -t 0 ]]; then
#   # Read all stdin
#   HOOK_DATA=$(cat)
# fi

# TRANSCRIPT=$(jq -r '.transcript_path // empty' <<<"$HOOK_DATA")

# --- Transcript handling ---
if [[ -n "$TRANSCRIPT" ]]; then
  if [[ -f "$TRANSCRIPT" ]]; then
    CLAUDE_RESPONSE=""
    while IFS= read -r line; do
      ROLE=$(jq -r '.message.role // empty' <<<"$line")
      [[ $ROLE == "assistant" ]] && CONTENT=$(jq -r '.message.content // empty' <<<"$line") && [[ -n $CONTENT ]] && CLAUDE_RESPONSE="$CONTENT"
    done <"$TRANSCRIPT"

    if [[ -n "$CLAUDE_RESPONSE" && -n "$OPENAI_KEY" ]]; then
      # build request JSON into a variable
      REQ=$(jq -n \
        --arg m "gpt-4o-mini" \
        --arg c "$CLAUDE_RESPONSE" \
        '{
          model:$m, temperature:0.3, max_tokens:100,
          messages:[
            {role:"system", content: "You are a professional tech lead in microsoft for provide solution any in code or system architecture based on analysis report. Explain those analysis result with single file not the whole project in 2-3 sentences, as if speaking naturally."},
            {role:"user", content:$c}
          ]
        }')

      # send JSON directly
      RESP=$(curl -s -X POST "https://api.openai.com/v1/chat/completions" \
        -H "Authorization: Bearer $OPENAI_KEY" \
        -H "Content-Type: application/json" \
        -d "$REQ")

      ANNOUNCEMENT=$(jq -r '.choices[0].message.content // empty' <<<"$RESP" || true)
      [[ -z "$ANNOUNCEMENT" ]] && ANNOUNCEMENT="Claude Code has finished analyzing the file"
    fi
  else
    echo "ERROR: Transcript file missing: $TRANSCRIPT"
  fi
else
  echo "No transcript path in hook data"
fi


# --- TTS ---
echo "Testing TTS with: $ANNOUNCEMENT"
if [[ -n "$ELEVEN_KEY" && -n "$VOICE_ID" ]]; then
  TMP=$(mktemp).mp3
  TTS_JSON=$(jq -n --arg t "$ANNOUNCEMENT" '{
    text:$t,model_id:"eleven_multilingual_v2",
    voice_settings:{stability:0.35,similarity_boost:0.85}
  }')
  RESP=$(curl -w "HTTPSTATUS:%{http_code}" -s -X POST \
    -H "xi-api-key: $ELEVEN_KEY" -H "Content-Type: application/json" \
    -d "$TTS_JSON" \
    "https://api.elevenlabs.io/v1/text-to-speech/$VOICE_ID?output_format=mp3_44100_128" \
    -o "$TMP")
  CODE=$(grep -o "HTTPSTATUS:[0-9]*" <<<"$RESP" | cut -d: -f2)
  echo "ElevenLabs HTTP code: $CODE"
  [[ -f "$TMP" ]] && echo "Audio size: $(stat -c%s "$TMP" 2>/dev/null || stat -f%z "$TMP" 2>/dev/null)"

  if [[ "$CODE" == "200" && -s "$TMP" ]]; then
    { command -v afplay && afplay "$TMP" && echo "afplay success"; } ||
    { command -v mpv && mpv --really-quiet --no-video "$TMP" && echo "mpv success"; } ||
    { command -v say && say "$ANNOUNCEMENT" && echo "say success"; } ||
    echo "No audio player available"
  else
    echo "TTS failed" || true
  fi
  rm -f "$TMP"
else
  echo "Missing ElevenLabs creds, trying system say..."
  { command -v say && say "$ANNOUNCEMENT" && echo "System say success"; } || echo "No TTS available"
fi