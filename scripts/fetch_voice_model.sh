#!/bin/bash
# Downloads the on-device narration model (about 223 MB) into ios/NarratorModel, which git ignores.
# Pocket TTS by Kyutai, converted to Core ML by FluidInference. CC BY 4.0.
# It also needs ios/NarratorModel/voice.bin, a voice cloned with FluidAudio:
#   fluidaudiocli tts "Hello" --backend pocket --clone-voice sample.wav --save-voice ios/NarratorModel/voice.bin
set -euo pipefail
cd "$(dirname "$0")/.."
base="https://huggingface.co/FluidInference/pocket-tts-coreml/resolve/c2e998e269e4d4b51f74061faddb8450cd8f9a9a"
out="ios/NarratorModel/Models/pocket-tts"
pack="v2.1/english_2026-10"
files=(encoder_recover_pinv.bin "$pack"/constants_bin/{bos_before_voice.bin,bos_emb.bin,speaker_proj_weight.bin,text_embed_table.bin,tokenizer.model}
  "$pack"/mimi_decoder.mlmodelc/{analytics/coremldata.bin,coremldata.bin,metadata.json,model.mil,weights/weight.bin}
  "$pack"/pocket_state.mlmodelc/{analytics/coremldata.bin,coremldata.bin,model.mil,weights/weight.bin})
for f in "${files[@]}"; do
  [ -s "$out/$f" ] && continue
  mkdir -p "$(dirname "$out/$f")"
  curl -fsSL --retry 3 -o "$out/$f.part" "$base/$f" && mv "$out/$f.part" "$out/$f"
  echo "$f"
done
[ -s ios/NarratorModel/voice.bin ] || echo "Still missing: ios/NarratorModel/voice.bin (see the top of this script)"
