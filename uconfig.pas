unit uconfig;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, IniFiles;

type
  TLightConfig = record
    Name: string;
    Address: string;
    Port: integer;
    LastOn: boolean;
    LastBrightness: integer;
    LastTemperature: integer;
  end;

  { TAppConfig }

  TAppConfig = class
  private
    FPath: string;
    FLights: array of TLightConfig;
    FLinkedMode: boolean;
    FPollInterval: integer;
    FWinLeft, FWinTop, FWinWidth, FWinHeight: integer;
    function GetLight(I: integer): TLightConfig;
    function GetCount: integer;
    procedure SetLight(I: integer; const V: TLightConfig);
  public
    constructor Create;
    procedure Load;
    procedure Save;
    function AddLight(const AName, AAddr: string; APort: integer): integer;
    procedure RemoveLight(I: integer);
    procedure ClearLights;
    procedure UpdateState(I: integer; AOn: boolean; ABright, ATemp: integer);
    function FindByAddress(const AAddr: string): integer;
    property Count: integer read GetCount;
    property Lights[I: integer]: TLightConfig read GetLight write SetLight;
    property LinkedMode: boolean read FLinkedMode write FLinkedMode;
    property PollInterval: integer read FPollInterval write FPollInterval;
    property WinLeft: integer read FWinLeft write FWinLeft;
    property WinTop: integer read FWinTop write FWinTop;
    property WinWidth: integer read FWinWidth write FWinWidth;
    property WinHeight: integer read FWinHeight write FWinHeight;
  end;

implementation

constructor TAppConfig.Create;
var
  Dir: string;
begin
  inherited;
  Dir := GetEnvironmentVariable('HOME') + '/.config/elgato-light-controller';
  if not DirectoryExists(Dir) then ForceDirectories(Dir);
  FPath := Dir + '/config.ini';
  SetLength(FLights, 0);
  FLinkedMode := True;
  FPollInterval := 3000;
  FWinLeft := -1; FWinTop := -1;
  FWinWidth := 720; FWinHeight := 700;
end;

function TAppConfig.GetLight(I: integer): TLightConfig;
begin Result := FLights[I]; end;

function TAppConfig.GetCount: integer;
begin Result := Length(FLights); end;

procedure TAppConfig.SetLight(I: integer; const V: TLightConfig);
begin FLights[I] := V; end;

procedure TAppConfig.Load;
var
  Ini: TIniFile;
  N, I: integer;
  S: string;
begin
  if not FileExists(FPath) then Exit;
  Ini := TIniFile.Create(FPath);
  try
    FLinkedMode := Ini.ReadBool('App', 'LinkedMode', True);
    FPollInterval := Ini.ReadInteger('App', 'PollInterval', 3000);
    FWinLeft := Ini.ReadInteger('App', 'WinLeft', -1);
    FWinTop := Ini.ReadInteger('App', 'WinTop', -1);
    FWinWidth := Ini.ReadInteger('App', 'WinWidth', 720);
    FWinHeight := Ini.ReadInteger('App', 'WinHeight', 700);
    N := Ini.ReadInteger('App', 'LightCount', 0);
    SetLength(FLights, N);
    for I := 0 to N - 1 do
    begin
      S := 'Light' + IntToStr(I);
      FLights[I].Name := Ini.ReadString(S, 'Name', 'Light ' + IntToStr(I + 1));
      FLights[I].Address := Ini.ReadString(S, 'Address', '');
      FLights[I].Port := Ini.ReadInteger(S, 'Port', 9123);
      FLights[I].LastOn := Ini.ReadBool(S, 'On', False);
      FLights[I].LastBrightness := Ini.ReadInteger(S, 'Brightness', 50);
      FLights[I].LastTemperature := Ini.ReadInteger(S, 'Temperature', 200);
    end;
  finally
    Ini.Free;
  end;
end;

procedure TAppConfig.Save;
var
  Ini: TIniFile;
  Secs: TStringList;
  I: integer;
  S: string;
begin
  Ini := TIniFile.Create(FPath);
  try
    Secs := TStringList.Create;
    try
      Ini.ReadSections(Secs);
      for I := 0 to Secs.Count - 1 do
        if Pos('Light', Secs[I]) = 1 then
          Ini.EraseSection(Secs[I]);
    finally
      Secs.Free;
    end;
    Ini.WriteBool('App', 'LinkedMode', FLinkedMode);
    Ini.WriteInteger('App', 'PollInterval', FPollInterval);
    Ini.WriteInteger('App', 'WinLeft', FWinLeft);
    Ini.WriteInteger('App', 'WinTop', FWinTop);
    Ini.WriteInteger('App', 'WinWidth', FWinWidth);
    Ini.WriteInteger('App', 'WinHeight', FWinHeight);
    Ini.WriteInteger('App', 'LightCount', Length(FLights));
    for I := 0 to High(FLights) do
    begin
      S := 'Light' + IntToStr(I);
      Ini.WriteString(S, 'Name', FLights[I].Name);
      Ini.WriteString(S, 'Address', FLights[I].Address);
      Ini.WriteInteger(S, 'Port', FLights[I].Port);
      Ini.WriteBool(S, 'On', FLights[I].LastOn);
      Ini.WriteInteger(S, 'Brightness', FLights[I].LastBrightness);
      Ini.WriteInteger(S, 'Temperature', FLights[I].LastTemperature);
    end;
  finally
    Ini.Free;
  end;
end;

function TAppConfig.AddLight(const AName, AAddr: string; APort: integer): integer;
var
  Idx: integer;
begin
  Idx := Length(FLights);
  SetLength(FLights, Idx + 1);
  FLights[Idx].Name := AName;
  FLights[Idx].Address := AAddr;
  FLights[Idx].Port := APort;
  FLights[Idx].LastOn := False;
  FLights[Idx].LastBrightness := 50;
  FLights[Idx].LastTemperature := 200;
  Result := Idx;
end;

procedure TAppConfig.RemoveLight(I: integer);
var
  J: integer;
begin
  for J := I to High(FLights) - 1 do
    FLights[J] := FLights[J + 1];
  SetLength(FLights, Length(FLights) - 1);
end;

procedure TAppConfig.ClearLights;
begin
  SetLength(FLights, 0);
end;

procedure TAppConfig.UpdateState(I: integer; AOn: boolean; ABright, ATemp: integer);
begin
  if (I < 0) or (I > High(FLights)) then Exit;
  FLights[I].LastOn := AOn;
  FLights[I].LastBrightness := ABright;
  FLights[I].LastTemperature := ATemp;
end;

function TAppConfig.FindByAddress(const AAddr: string): integer;
var
  I: integer;
begin
  for I := 0 to High(FLights) do
    if CompareText(FLights[I].Address, AAddr) = 0 then Exit(I);
  Result := -1;
end;

end.
