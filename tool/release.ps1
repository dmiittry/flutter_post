# Выпуск новой версии «Пост А-Групп» с компьютера Windows одной командой:
#   release.cmd                 — тесты, сборка, установщик, подпись, выкладка на сервер
#   release.cmd -SkipTests      — без тестов
#   release.cmd -NoUpload       — только собрать установщик и latest.json (installer\Output)
#   release.cmd -Force          — выложить, даже если на сервере та же или более новая версия
#
# Нужно на этом ПК (один раз):
#   Flutter, Visual Studio 2022 с «Разработка классических приложений на C++», Inno Setup 6, Git;
#   %USERPROFILE%\.agroup-post-update-key — ключ подписи обновлений;
#   %USERPROFILE%\.ssh\gsm_deploy        — SSH-ключ выкладки на сервер (тот же, что у программы заправки;
#                                         на сервере у gsm-deploy должно быть право записи в /var/www/post-updates).
param(
    [switch]$SkipTests,
    [switch]$NoUpload,
    [switch]$Force,
    [string]$SigningKey = "$env:USERPROFILE\.agroup-post-update-key",
    [string]$SshKey = "$env:USERPROFILE\.ssh\gsm_deploy",
    [string]$DeployHost = '109.71.242.5',
    [string]$DeployUser = 'gsm-deploy',
    [string]$DeployPath = '/var/www/post-updates',
    [string]$PublicUrl = 'https://agroup14.ru/downloads/post'
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

function Step($text) { Write-Host ''; Write-Host "==> $text" -ForegroundColor Cyan }
function Fail($text) { Write-Host ''; Write-Host "ОШИБКА: $text" -ForegroundColor Red; exit 1 }
function Run([string]$exe, [string[]]$arguments) {
    & $exe @arguments
    if ($LASTEXITCODE -ne 0) { Fail "$exe $($arguments -join ' ') завершился с кодом $LASTEXITCODE" }
}
function Find-Iscc {
    $cmd = Get-Command iscc.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    foreach ($p in "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe", "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe") {
        if (Test-Path $p) { return $p }
    }
    return $null
}

# ---------------------------------------------------------------- проверки
Step 'Проверка окружения'
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) { Fail 'Не найден flutter. Установите Flutter и добавьте его в PATH.' }
$iscc = Find-Iscc
if (-not $iscc) { Fail 'Не найден Inno Setup 6. Установите: winget install JRSoftware.InnoSetup' }
if (-not (Test-Path $SigningKey)) { Fail "Нет ключа подписи $SigningKey (скопируйте файл .agroup-post-update-key с Mac)." }
if (-not $NoUpload) {
    if (-not (Test-Path $SshKey)) { Fail "Нет SSH-ключа $SshKey (скопируйте файл ~/.ssh/gsm_deploy с Mac)." }
    if (-not (Get-Command scp -ErrorAction SilentlyContinue)) { Fail 'Нет scp. Включите «Клиент OpenSSH» в Параметры → Приложения → Дополнительные компоненты.' }
    # OpenSSH для Windows отказывается работать с ключом, к которому есть доступ у других пользователей.
    icacls $SshKey /inheritance:r /grant:r "${env:USERNAME}:(F)" | Out-Null
    # Ключ, открытый в Блокноте или скопированный через буфер, часто получает переводы строк Windows,
    # метку BOM или кодировку UTF-16 — ssh тогда пишет «invalid format». Приводим к виду, который понимает ssh.
    $raw = [IO.File]::ReadAllBytes($SshKey)
    $text = if ($raw.Length -ge 2 -and $raw[0] -eq 0xFF -and $raw[1] -eq 0xFE) { [Text.Encoding]::Unicode.GetString($raw, 2, $raw.Length - 2) }
            elseif ($raw.Length -ge 3 -and $raw[0] -eq 0xEF -and $raw[1] -eq 0xBB -and $raw[2] -eq 0xBF) { [Text.Encoding]::ASCII.GetString($raw, 3, $raw.Length - 3) }
            else { [Text.Encoding]::ASCII.GetString($raw) }
    $clean = ($text -replace "`r", '').Trim() + "`n"
    if ($clean -ne $text) { [IO.File]::WriteAllText($SshKey, $clean, (New-Object Text.ASCIIEncoding)) }
    if ($clean -notmatch '^-----BEGIN OPENSSH PRIVATE KEY-----') {
        Fail "$SshKey — это не закрытый SSH-ключ (возможно, скопирован gsm_deploy.pub). Скопируйте с Mac файл ~/.ssh/gsm_deploy без .pub, не открывая его."
    }
    $pub = & ssh-keygen -y -f $SshKey 2>&1
    if ($LASTEXITCODE -ne 0) { Fail "SSH-ключ $SshKey повреждён ($pub). Скопируйте с Mac файл ~/.ssh/gsm_deploy заново, не открывая его в редакторе." }
    Write-Host "SSH-ключ: $(($pub -split ' ')[1].Substring(0, 16))…"
}

$pubspec = Get-Content pubspec.yaml -Raw -Encoding UTF8
$version = [regex]::Match($pubspec, '(?m)^version:\s*([0-9.]+)').Groups[1].Value
$appVersion = [regex]::Match((Get-Content lib\core\controller.dart -Raw -Encoding UTF8), "(?m)^const appVersion = '([0-9.]+)'").Groups[1].Value
if (-not $version) { Fail 'Не удалось прочитать version из pubspec.yaml' }
if ($version -ne $appVersion) { Fail "Версия в pubspec.yaml ($version) не совпадает с appVersion в lib\core\controller.dart ($appVersion). Поднимайте версию командой: dart run tool/bump.dart <версия>" }
Write-Host "Версия: $version"

$dirty = git status --porcelain
if ($dirty) { Write-Host 'Внимание: есть незакоммиченные изменения — в сборку попадут и они.' -ForegroundColor Yellow }
Write-Host "Коммит: $(git log -1 --format='%h %s')"

if (-not $NoUpload -and -not $Force) {
    try {
        $current = Invoke-RestMethod -Uri "$PublicUrl/latest.json" -Headers @{ 'Cache-Control' = 'no-cache' } -TimeoutSec 20
        Write-Host "На сервере сейчас: $($current.version)"
        if ([version]$version -le [version]$current.version) {
            Fail "Версия $version не новее опубликованной $($current.version). Поднимите версию (dart run tool/bump.dart) или запустите с -Force."
        }
    } catch [System.Net.WebException] {
        if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 404) { Write-Host 'На сервере пока нет ни одной версии.' }
        else { Fail "Не удалось прочитать $PublicUrl/latest.json: $($_.Exception.Message)" }
    }
}

# ---------------------------------------------------------------- сборка
Step 'Зависимости'
Run flutter @('pub', 'get')

if (-not $SkipTests) {
    Step 'Тесты'
    Run flutter @('test')
}

Step 'Сборка программы (несколько минут)'
Run flutter @('build', 'windows', '--release')
$release = 'build\windows\x64\runner\Release'
foreach ($dll in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
    Copy-Item "$env:WINDIR\System32\$dll" $release -Force
}

Step 'Установщик'
Remove-Item installer\Output -Recurse -Force -ErrorAction SilentlyContinue
Run $iscc @("/DAppVersion=$version", 'installer\post.iss')
$exeName = "post-agroup-setup-$version.exe"
$exe = "installer\Output\$exeName"
if (-not (Test-Path $exe)) { Fail "Не найден $exe" }

Step 'Подпись latest.json'
$env:UPDATE_SIGNING_KEY = (Get-Content $SigningKey -Raw).Trim()
try {
    Run dart @('run', 'tool/sign_update.dart', $exe, $version, 'installer\Output\latest.json')
} finally {
    Remove-Item Env:\UPDATE_SIGNING_KEY -ErrorAction SilentlyContinue
}

$size = [math]::Round((Get-Item $exe).Length / 1MB, 1)
if ($NoUpload) {
    Step 'Готово (без выкладки)'
    Write-Host "Установщик: $root\$exe ($size МБ)"
    Write-Host "Описание:   $root\installer\Output\latest.json"
    exit 0
}

# ---------------------------------------------------------------- выкладка
Step "Выкладка на $DeployHost"
$ssh = @('-i', $SshKey, '-o', 'IdentitiesOnly=yes', '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes', '-o', "UserKnownHostsFile=$root\tool\deploy_known_hosts")
$target = "$DeployUser@${DeployHost}"
# Сначала под временными именами, затем одно переименование: программы не увидят недокачанный файл.
Run scp ($ssh + @($exe, "${target}:$DeployPath/$exeName.part"))
Run scp ($ssh + @('installer\Output\latest.json', "${target}:$DeployPath/latest.json.part"))
Run ssh ($ssh + @($target, "cd '$DeployPath' && mv '$exeName.part' '$exeName' && cp '$exeName' post-agroup-setup.exe.part && mv post-agroup-setup.exe.part post-agroup-setup.exe && mv latest.json.part latest.json"))

Step 'Проверка'
$published = Invoke-RestMethod -Uri "$PublicUrl/latest.json?t=$([DateTimeOffset]::Now.ToUnixTimeSeconds())" -Headers @{ 'Cache-Control' = 'no-cache' } -TimeoutSec 20
if ($published.version -ne $version) { Fail "На сервере версия $($published.version), ожидалась $version" }
$head = Invoke-WebRequest -Uri "$PublicUrl/$exeName" -Method Head -UseBasicParsing -TimeoutSec 20
Write-Host "latest.json: версия $($published.version)"
Write-Host "Установщик:  $PublicUrl/$exeName ($size МБ, HTTP $($head.StatusCode))"
Write-Host ''
Write-Host "Версия $version опубликована. Программы обновятся в течение 6 часов или сразу по кнопке «Проверить обновления» в настройках." -ForegroundColor Green
