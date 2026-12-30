@echo off
REM Downloads the speaker-verification model (CAM++ en voxceleb, ~29 MB) that the
REM voice gate uses. One-time; the model is gitignored (too big for the repo).
set "MODEL=%~dp0wake\models\campplus_en.onnx"
if exist "%MODEL%" (
  echo Speaker model already present: %MODEL%
) else (
  echo Downloading speaker model...
  powershell -NoProfile -Command "New-Item -ItemType Directory -Force '%~dp0wake\models' ^| Out-Null; Invoke-WebRequest -Uri 'https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/3dspeaker_speech_campplus_sv_en_voxceleb_16k.onnx' -OutFile '%MODEL%'"
  echo Done.
)
pause
