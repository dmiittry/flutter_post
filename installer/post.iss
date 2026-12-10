; Установщик «Пост А-Групп» (Inno Setup 6). Собирается после flutter build windows:
;   ISCC.exe /DAppVersion=1.0.0 installer\post.iss  →  installer\Output\post-agroup-setup-1.0.0.exe
#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#define AppTitle "Пост А-Групп"
#define AppExe "agroup_post.exe"

[Setup]
AppId={{D10261A8-62DD-4753-A890-A1DD8AE188BA}
AppName={#AppTitle}
AppVersion={#AppVersion}
AppVerName={#AppTitle} {#AppVersion}
AppPublisher=А-Групп
DefaultDirName={autopf}\AGroup Post
DefaultGroupName={#AppTitle}
DisableProgramGroupPage=yes
OutputDir=Output
OutputBaseFilename=post-agroup-setup-{#AppVersion}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
; Ставится для текущего пользователя в %LOCALAPPDATA%\Programs — обновления не просят пароль администратора.
PrivilegesRequired=lowest
CloseApplications=force
RestartApplications=no
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppTitle}

[Languages]
Name: "ru"; MessagesFile: "compiler:Languages\Russian.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
; Вся папка сборки Flutter (exe, flutter_windows.dll, sqlite3.dll, data\ со встроенным бланком) и библиотеки Visual C++.
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#AppTitle}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppTitle}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppTitle}}"; Flags: nowait postinstall skipifsilent
; Автообновление из программы (setup.exe /VERYSILENT /UPDATE=1): после установки сразу открыть новую версию.
Filename: "{app}\{#AppExe}"; Flags: nowait; Check: IsUpdate

[Code]
function IsUpdate: Boolean;
begin
  Result := ExpandConstant('{param:UPDATE|0}') = '1';
end;

// Данные программы (реестр, очередь, настройки маршрутов, журнал) лежат в %APPDATA%\A-Group\Post A-Group
// и при удалении программы не стираются — неотправленные ПЛ не пропадут при переустановке.
