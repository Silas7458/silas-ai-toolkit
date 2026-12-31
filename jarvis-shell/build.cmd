@echo off
REM Build Jarvis into bin\ (needs Node and Rust). Quit Jarvis from its tray menu first.
cd /d "%~dp0"
if not exist node_modules call npm install || exit /b 1
node build.mjs || exit /b 1
cargo build --release --manifest-path overlay-app\Cargo.toml || exit /b 1
if not exist bin\model mkdir bin\model
for %%f in (jarvis.exe claude-bar.exe claude-chats.exe onnxruntime.dll sherpa-onnx-c-api.dll) do copy /y overlay-app\target\release\%%f bin\ >nul || exit /b 1
if exist bin\model\encoder.onnx goto done
set M=sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01
curl -L -o "%TEMP%\%M%.tar.bz2" https://github.com/k2-fsa/sherpa-onnx/releases/download/kws-models/%M%.tar.bz2 || exit /b 1
REM Windows' own tar by full path: Git's tar comes first in some shells and cannot read C:\ paths
"%SystemRoot%\System32\tar.exe" -xf "%TEMP%\%M%.tar.bz2" -C "%TEMP%" || exit /b 1
for %%p in (encoder decoder joiner) do copy /y "%TEMP%\%M%\%%p-epoch-12-avg-2-chunk-16-left-64.int8.onnx" bin\model\%%p.onnx >nul || exit /b 1
copy /y "%TEMP%\%M%\tokens.txt" bin\model\ >nul || exit /b 1
:done
echo OK - built bin\jarvis.exe
