# FinanceAI evaluation startup (Windows)

This runs the **production Firebase flavor in debug mode** so the Pixel emulator can reach the local HTTP backend. It does not deploy or change Firebase resources.

## One-time setup

1. Start the Pixel 9 Pro Android emulator. Ensure Flutter and the Android SDK are on `PATH` and `backend\.venv\Scripts\python.exe` exists.
2. Create `.env.local.ps1` from `.env.example` and set the Groq key. The launcher uses existing Google ADC for Firebase Admin authentication and verifies token availability. Run `gcloud.cmd auth application-default login` first if ADC is not authorized. A service-account JSON file is optional; when supplied, its project ID must be `financeai-52905`.
3. The launcher explicitly selects `financeai-52905`; Android production config is checked by the build.

## Start

From any directory, run this in PowerShell:

```powershell
.\start.bat
```

The batch file resolves its own project directory and passes any optional arguments (such as `-DeviceId emulator-5554`) to the existing PowerShell launcher.

The launcher checks configuration and port 5000, starts Flask with the local virtual environment on `127.0.0.1:5000`, waits for `/health`, then runs `flutter run --flavor production --debug` with `http://10.0.2.2:5000`. If Flutter lists multiple devices, rerun with `-DeviceId emulator-5554` (or the ID shown by `flutter devices`). It does not terminate an existing listener on port 5000.

## Stop and restart

Press `q` in the Flutter terminal to quit. The launcher then stops only the Flask process it started. To restart, run ` .\start.bat` again from the project directory. If the terminal is interrupted unexpectedly and port 5000 remains occupied, identify its owner with `Get-NetTCPConnection -LocalPort 5000 -State Listen | Select-Object OwningProcess`; stop it manually only after confirming it is your old Flask instance.

## Demonstration notes

Sign in with an existing production account to show its records. Prediction needs at least 18 completed expense months, with the latest three consecutive; use a dedicated test account with isolated synthetic transactions if existing history is insufficient. Do not alter the original account's records. General chatbot advice requires a working Groq key and network access; personal totals use validated, account-scoped Flutter summaries.
