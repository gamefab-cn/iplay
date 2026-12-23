#ifndef AppVersion
  #define AppVersion "0.1.1"
#endif
#ifndef SourceDir
  #define SourceDir "..\dist\windows"
#endif
#ifndef OutputDir
  #define OutputDir "..\dist"
#endif

#define AppName "iplay"
#define AppExeName "iplay.exe"
#define AppPublisher "iplay"
#define AppURL "https://github.com/gamefab-cn/iplay"
#define AppId "{{A9E4B7C2-5F31-4E8A-9C1D-3B6F2E8D4A10}"

[Setup]
AppId={#AppId}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppURL}
AppSupportURL={#AppURL}
AppUpdatesURL={#AppURL}
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
AllowNoIcons=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputDir}
OutputBaseFilename=iplay-setup-windows-x64
SetupIconFile=..\project\iplay.ico
UninstallDisplayIcon={app}\{#AppExeName}
UninstallDisplayName={#AppName}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no
ChangesAssociations=yes

[Languages]
Name: "chinesesimplified"; MessagesFile: "compiler:Default.isl,ChineseSimplified.isl"

[CustomMessages]
chinesesimplified.TaskGroupIntegration=系统集成：
chinesesimplified.TaskFileAssoc=在 Windows「打开方式」中注册常见音视频格式
chinesesimplified.TaskContextMenu=在音视频文件右键菜单添加“使用 iplay 播放”
chinesesimplified.TaskBtAssoc=关联 .torrent 种子文件与 magnet: 磁力链接（边下边播）
chinesesimplified.ContextMenuLabel=使用 iplay 播放
chinesesimplified.MediaFileDesc=iplay 媒体文件
chinesesimplified.AppCapabilitiesDesc=iplay 轻量级本地音视频播放器（支持 Direct3D 12 硬件加速与离线实时字幕）
chinesesimplified.RemoveUserDataPrompt=是否同时删除用户配置与已下载的离线字幕模型？%n%n选择“否”将保留已下载的模型文件，方便以后重新安装时直接使用。

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"
Name: "fileassoc"; Description: "{cm:TaskFileAssoc}"; GroupDescription: "{cm:TaskGroupIntegration}"
Name: "contextmenu"; Description: "{cm:TaskContextMenu}"; GroupDescription: "{cm:TaskGroupIntegration}"
Name: "btassoc"; Description: "{cm:TaskBtAssoc}"; GroupDescription: "{cm:TaskGroupIntegration}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExeName}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; Tasks: desktopicon

[Registry]
; Register application path & OpenWith entry
Root: HKA; Subkey: "Software\Classes\Applications\{#AppExeName}"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "{#AppName}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Applications\{#AppExeName}\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\{#AppExeName},0"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\Applications\{#AppExeName}\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#AppExeName}"" -- ""%1"""; Flags: uninsdeletekey

; ProgID for gentle Windows 10/11 file association
Root: HKA; Subkey: "Software\Classes\iplay.Media"; ValueType: string; ValueData: "{cm:MediaFileDesc}"; Flags: uninsdeletekey; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\iplay.Media\DefaultIcon"; ValueType: string; ValueData: "{app}\{#AppExeName},0"; Flags: uninsdeletekey; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\iplay.Media\shell\open\command"; ValueType: string; ValueData: """{app}\{#AppExeName}"" -- ""%1"""; Flags: uninsdeletekey; Tasks: fileassoc

; Optional .torrent and magnet: associations for BT streaming
Root: HKA; Subkey: "Software\Classes\.torrent\OpenWithProgids"; ValueType: none; ValueName: "iplay.Media"; Flags: uninsdeletevalue; Tasks: btassoc
Root: HKA; Subkey: "Software\{#AppName}\Capabilities\FileAssociations"; ValueType: string; ValueName: ".torrent"; ValueData: "iplay.Media"; Flags: uninsdeletevalue; Tasks: btassoc
Root: HKA; Subkey: "Software\Classes\magnet"; ValueType: string; ValueData: "URL:Magnet Protocol"; Flags: uninsdeletekey; Tasks: btassoc
Root: HKA; Subkey: "Software\Classes\magnet"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""; Flags: uninsdeletevalue; Tasks: btassoc
Root: HKA; Subkey: "Software\Classes\magnet\DefaultIcon"; ValueType: string; ValueData: "{app}\{#AppExeName},0"; Flags: uninsdeletekey; Tasks: btassoc
Root: HKA; Subkey: "Software\Classes\magnet\shell\open\command"; ValueType: string; ValueData: """{app}\{#AppExeName}"" -- ""%1"""; Flags: uninsdeletekey; Tasks: btassoc

; RegisteredApplications for Windows "Default Apps" settings
Root: HKA; Subkey: "Software\RegisteredApplications"; ValueType: string; ValueName: "{#AppName}"; ValueData: "Software\{#AppName}\Capabilities"; Flags: uninsdeletevalue; Tasks: fileassoc
Root: HKA; Subkey: "Software\{#AppName}\Capabilities"; ValueType: string; ValueName: "ApplicationName"; ValueData: "{#AppName}"; Flags: uninsdeletekey; Tasks: fileassoc
Root: HKA; Subkey: "Software\{#AppName}\Capabilities"; ValueType: string; ValueName: "ApplicationDescription"; ValueData: "{cm:AppCapabilitiesDesc}"; Flags: uninsdeletekey; Tasks: fileassoc

; File associations (OpenWithProgids + Default Apps Capabilities + Context Menu)
#define RegisterMediaExt(str Ext) \
  'Root: HKA; Subkey: "Software\Classes\' + Ext + '\OpenWithProgids"; ValueType: none; ValueName: "iplay.Media"; Flags: uninsdeletevalue; Tasks: fileassoc' + NewLine + \
  'Root: HKA; Subkey: "Software\' + AppName + '\Capabilities\FileAssociations"; ValueType: string; ValueName: "' + Ext + '"; ValueData: "iplay.Media"; Flags: uninsdeletevalue; Tasks: fileassoc' + NewLine + \
  'Root: HKA; Subkey: "Software\Classes\SystemFileAssociations\' + Ext + '\shell\PlayWithIplay"; ValueType: string; ValueData: "{cm:ContextMenuLabel}"; Flags: uninsdeletekey; Tasks: contextmenu' + NewLine + \
  'Root: HKA; Subkey: "Software\Classes\SystemFileAssociations\' + Ext + '\shell\PlayWithIplay"; ValueType: string; ValueName: "Icon"; ValueData: """{app}\' + AppExeName + '"",0"; Flags: uninsdeletekey; Tasks: contextmenu' + NewLine + \
  'Root: HKA; Subkey: "Software\Classes\SystemFileAssociations\' + Ext + '\shell\PlayWithIplay\command"; ValueType: string; ValueData: """{app}\' + AppExeName + '"" -- ""%1"""; Flags: uninsdeletekey; Tasks: contextmenu'

#emit RegisterMediaExt(".mp4")
#emit RegisterMediaExt(".mkv")
#emit RegisterMediaExt(".mov")
#emit RegisterMediaExt(".webm")
#emit RegisterMediaExt(".avi")
#emit RegisterMediaExt(".flv")
#emit RegisterMediaExt(".m4v")
#emit RegisterMediaExt(".ts")
#emit RegisterMediaExt(".wmv")
#emit RegisterMediaExt(".mp3")
#emit RegisterMediaExt(".flac")
#emit RegisterMediaExt(".wav")
#emit RegisterMediaExt(".ogg")
#emit RegisterMediaExt(".m4a")
#emit RegisterMediaExt(".aac")
#emit RegisterMediaExt(".opus")

[Run]
Filename: "{app}\{#AppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(AppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent

[Code]
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  UserDataDir: string;
begin
  if (CurUninstallStep = usPostUninstall) and (not UninstallSilent) then
  begin
    UserDataDir := ExpandConstant('{userappdata}\Godot\app_userdata\iplay');
    if DirExists(UserDataDir) then
    begin
      if MsgBox(ExpandConstant('{cm:RemoveUserDataPrompt}'), mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
      begin
        DelTree(UserDataDir, True, True, True);
      end;
    end;
  end;
end;
