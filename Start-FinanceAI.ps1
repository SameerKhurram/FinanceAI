param([string]$DeviceId = '')

$ErrorActionPreference = 'Stop'
$projectRoot = $PSScriptRoot
$python = Join-Path $projectRoot 'backend\.venv\Scripts\python.exe'
$config = Join-Path $projectRoot '.env.local.ps1'
$backend = $null

if (-not (Test-Path -LiteralPath $python -PathType Leaf)) {
    throw 'Backend virtual environment missing. See STARTUP.md.'
}
if (Test-Path -LiteralPath $config -PathType Leaf) { . $config }

$env:FIREBASE_PROJECT_ID = 'financeai-52905'
if ([string]::IsNullOrWhiteSpace($env:GROQ_CHAT_MODEL)) {
    $env:GROQ_CHAT_MODEL = 'openai/gpt-oss-120b'
}
if ([string]::IsNullOrWhiteSpace($env:GROQ_API_KEY) -or $env:GROQ_API_KEY -eq 'YOUR_GROQ_API_KEY') {
    throw 'GROQ_API_KEY is missing. Configure .env.local.ps1 as described in STARTUP.md.'
}
$gcloud = Get-Command gcloud.cmd -ErrorAction SilentlyContinue
if ([string]::IsNullOrWhiteSpace($env:GOOGLE_APPLICATION_CREDENTIALS)) {
    if (-not $gcloud) { throw 'Google ADC is unavailable. Run gcloud.cmd auth application-default login, then retry.' }
    & $gcloud.Source auth application-default print-access-token 1>$null 2>$null
    if ($LASTEXITCODE -ne 0) { throw 'Google ADC is not authorized. Run gcloud.cmd auth application-default login, then retry.' }
} else {
    if (-not (Test-Path -LiteralPath $env:GOOGLE_APPLICATION_CREDENTIALS -PathType Leaf)) {
        throw 'GOOGLE_APPLICATION_CREDENTIALS points to a missing file.'
    }
    try { $credentialProject = (Get-Content -LiteralPath $env:GOOGLE_APPLICATION_CREDENTIALS -Raw | ConvertFrom-Json).project_id }
    catch { throw 'Firebase Admin credential JSON could not be read.' }
    if ($credentialProject -ne 'financeai-52905') {
        throw 'Firebase Admin credential belongs to a different project; production startup stopped.'
    }
}

$flutter = (Get-Command flutter -ErrorAction SilentlyContinue).Source
if (-not $flutter) { throw 'Flutter is missing from PATH. See STARTUP.md.' }

$listener = Get-NetTCPConnection -LocalPort 5000 -State Listen -ErrorAction SilentlyContinue
if ($listener) { throw 'Port 5000 is already in use. Stop that process manually before starting FinanceAI.' }

try {
    $backend = Start-Process -FilePath $python -ArgumentList 'backend/app.py' -WorkingDirectory $projectRoot -WindowStyle Hidden -PassThru
    $ready = $false
    for ($attempt = 0; $attempt -lt 30; $attempt++) {
        if ($backend.HasExited) { throw 'Flask exited before becoming ready. Check backend dependencies and configuration.' }
        try {
            $health = Invoke-RestMethod -Uri 'http://127.0.0.1:5000/health' -TimeoutSec 1
            if ($health.status -eq 'ok') { $ready = $true; break }
        } catch { Start-Sleep -Milliseconds 500 }
    }
    if (-not $ready) { throw 'Flask did not become ready on port 5000.' }
    Write-Host 'Backend ready. Launching FinanceAI Production (debug) on the emulator.'
    $flutterArguments = @('run', '--flavor', 'production', '--debug', '--dart-define=FINANCEAI_BACKEND_BASE_URL=http://10.0.2.2:5000')
    if ($DeviceId) { $flutterArguments += @('-d', $DeviceId) }
    & $flutter @flutterArguments
    if ($LASTEXITCODE -ne 0) { throw "Flutter exited with code $LASTEXITCODE." }
} finally {
    if ($backend) {
        $backend.Refresh()
        if (-not $backend.HasExited) {
            Stop-Process -Id $backend.Id -ErrorAction SilentlyContinue
            Write-Host 'Stopped the Flask process started by this launcher.'
        }
    }
}
