#!/usr/bin/env bash
# Video/Audio transcription using mlx-whisper (Apple Silicon)
# Usage: transcribe.sh <URL_or_FILE> [model_name]
#
# Outputs:
#   /tmp/whisper_output.txt  — plain text transcript
#   /tmp/whisper_output.json — JSON with timestamps

set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

URL="${1:?Usage: transcribe.sh <URL_or_FILE> [model]}"
MODEL="${2:-mlx-community/whisper-medium-mlx}"

# Find Python with mlx_whisper installed
if [[ -n "${WHISPER_PYTHON:-}" ]]; then
    PYTHON="${WHISPER_PYTHON}"
elif command -v python3 &>/dev/null && python3 -c "import mlx_whisper" 2>/dev/null; then
    PYTHON="python3"
else
    # Search common venv locations
    for candidate in \
        "${HOME}/.openclaw/venvs/whisper/bin/python3" \
        "${HOME}/.venvs/whisper/bin/python3" \
        "${HOME}/venvs/whisper/bin/python3"; do
        if [[ -x "${candidate}" ]] && "${candidate}" -c "import mlx_whisper" 2>/dev/null; then
            PYTHON="${candidate}"
            break
        fi
    done
fi

if [[ -z "${PYTHON:-}" ]]; then
    echo "ERROR: Cannot find Python with mlx_whisper installed."
    echo ""
    echo "Install it:"
    echo "  python3 -m venv ~/.openclaw/venvs/whisper"
    echo "  ~/.openclaw/venvs/whisper/bin/pip install mlx-whisper"
    echo ""
    echo "Or set WHISPER_PYTHON to your venv python path:"
    echo "  export WHISPER_PYTHON=/path/to/venv/bin/python3"
    exit 1
fi

AUDIO_FILE="/tmp/whisper_audio"
OUTPUT_TXT="/tmp/whisper_output.txt"
OUTPUT_JSON="/tmp/whisper_output.json"

# Clean up previous files
rm -f "${AUDIO_FILE}"* "${OUTPUT_TXT}" "${OUTPUT_JSON}"

echo "=== Video Whisper Transcription ==="
echo "Input: ${URL}"
echo "Model: ${MODEL}"
echo "Python: ${PYTHON}"
echo ""

# Step 1: Get audio
if [[ -f "${URL}" ]]; then
    echo "[1/2] Extracting audio from local file..."
    ffmpeg -i "${URL}" -vn -acodec pcm_s16le -ar 16000 -ac 1 "${AUDIO_FILE}.wav" -y -loglevel error
else
    echo "[1/2] Downloading audio..."

    YTDLP_ARGS=(
        -x
        --audio-format wav
        --audio-quality 0
        -o "${AUDIO_FILE}.%(ext)s"
        --no-playlist
        --no-warnings
    )

    if [[ "${URL}" == *"douyin"* ]] || [[ "${URL}" == *"xiaohongshu"* ]]; then
        YTDLP_ARGS+=(--cookies-from-browser chrome)
    fi

    yt-dlp "${YTDLP_ARGS[@]}" "${URL}" 2>&1

    if [[ ! -f "${AUDIO_FILE}.wav" ]]; then
        DOWNLOADED=$(ls "${AUDIO_FILE}".* 2>/dev/null | head -1)
        if [[ -z "${DOWNLOADED}" ]]; then
            echo "ERROR: Failed to download audio"
            exit 1
        fi
        ffmpeg -i "${DOWNLOADED}" -vn -acodec pcm_s16le -ar 16000 -ac 1 "${AUDIO_FILE}.wav" -y -loglevel error
        rm -f "${DOWNLOADED}"
    fi
fi

if [[ ! -f "${AUDIO_FILE}.wav" ]]; then
    echo "ERROR: No audio file produced"
    exit 1
fi

DURATION=$(ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "${AUDIO_FILE}.wav" 2>/dev/null || echo "unknown")
echo "Audio duration: ${DURATION}s"
echo ""

# Step 2: Transcribe
echo "[2/2] Transcribing with Whisper (${MODEL})..."
START_TIME=$(date +%s)

${PYTHON} -c "
import mlx_whisper
import json

result = mlx_whisper.transcribe(
    '${AUDIO_FILE}.wav',
    path_or_hf_repo='${MODEL}',
    verbose=False,
    word_timestamps=False
)

with open('${OUTPUT_TXT}', 'w', encoding='utf-8') as f:
    f.write(result['text'].strip())

segments = []
for seg in result.get('segments', []):
    segments.append({
        'start': round(seg['start'], 2),
        'end': round(seg['end'], 2),
        'text': seg['text'].strip()
    })

with open('${OUTPUT_JSON}', 'w', encoding='utf-8') as f:
    json.dump({
        'text': result['text'].strip(),
        'language': result.get('language', 'unknown'),
        'segments': segments
    }, f, ensure_ascii=False, indent=2)

print(f'Segments: {len(segments)}')
print(f'Characters: {len(result[\"text\"].strip())}')
"

END_TIME=$(date +%s)
ELAPSED=$((END_TIME - START_TIME))

echo ""
echo "=== Done ==="
echo "Time: ${ELAPSED}s"
echo "Text: ${OUTPUT_TXT}"
echo "JSON: ${OUTPUT_JSON}"

rm -f "${AUDIO_FILE}"*

echo ""
echo "=== Preview (first 500 chars) ==="
head -c 500 "${OUTPUT_TXT}"
echo ""
