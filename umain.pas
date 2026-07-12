unit umain;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, StdCtrls,
  ComCtrls, ExtCtrls, LCLType,
  uconfig, ulightmanager;

type
  TDiscoverMode = (dmAvahi, dmSubnet);

  { TDiscoverThread }
  TDiscoverThread = class(TThread)
  private
    FMode: TDiscoverMode;
    FLights: TFoundLightArray;
    FDone: LongInt;
    function GetDone: boolean;
    function GetCancelled: boolean;
  public
    constructor Create(AMode: TDiscoverMode);
    procedure Execute; override;
    function CancellationRequested: boolean;
    property Done: boolean read GetDone;
    property Cancelled: boolean read GetCancelled;
    property Lights: TFoundLightArray read FLights;
  end;

  { TPollThread — fetches state from all lights in background }
  TPollTarget = record
    Address: string;
    Port: integer;
  end;
  TPollResult = record
    Online: boolean;
    IsOn: boolean;
    Brightness: integer;
    Temperature: integer;
  end;

  TPollThread = class(TThread)
  private
    FTargets: array of TPollTarget;
    FResults: array of TPollResult;
    FDone: LongInt;
    function GetDone: boolean;
  public
    SendGen: integer;  // snapshot of FSendGen at creation — stale if changed
    constructor Create(const ATargets: array of TPollTarget);
    procedure Execute; override;
    function ResultCount: integer;
    function GetResult(I: integer): TPollResult;
    property Done: boolean read GetDone;
  end;

  { TSendThread — sends state to one or more lights in background }
  TSendTarget = record
    Address: string;
    Port: integer;
  end;
  TSendResult = record
    Success: boolean;
  end;

  TSendThread = class(TThread)
  private
    FTargets: array of TSendTarget;
    FResults: array of TSendResult;
    FIsOn: boolean;
    FBright: integer;
    FTemp: integer;
    FDone: LongInt;
    function GetDone: boolean;
  public
    Linked: boolean;      // context for completion handler
    SelIdx: integer;      // context for completion handler
    constructor Create(const ATargets: array of TSendTarget;
      AOn: boolean; ABright, ATemp: integer);
    procedure Execute; override;
    function ResultCount: integer;
    function GetResult(I: integer): TSendResult;
    property IsOn: boolean read FIsOn;
    property Bright: integer read FBright;
    property Temp: integer read FTemp;
    property Done: boolean read GetDone;
  end;

  { TMainForm }
  TMainForm = class(TForm)
  private
    FConfig: TAppConfig;
    FOnline: array of boolean;
    FUpdating: boolean;

    // -- Top --
    PnlTop: TPanel;
    LblTitle, LblStatus: TLabel;

    // -- Left panel --
    PnlLeft: TPanel;
    LblLights: TLabel;
    LstLights: TListBox;
    BtnAdd, BtnRemove, BtnRename: TButton;
    BtnAvahi, BtnScanNet: TButton;
    BtnConnectAll, BtnClearAll: TButton;
    BtnCancelScan: TButton;
    ChkLinked: TCheckBox;

    // -- Right panel --
    PnlRight: TPanel;
    LblInfo: TLabel;
    GrpPower: TGroupBox;
    BtnOn, BtnOff, BtnToggle: TButton;
    GrpBright: TGroupBox;
    TrkBright: TTrackBar;
    LblBrightVal: TLabel;
    GrpTemp: TGroupBox;
    TrkTemp: TTrackBar;
    LblTempVal, LblWarm, LblCool: TLabel;
    GrpPresets: TGroupBox;
    BtnPWarm, BtnPNeutral, BtnPCool, BtnPMax: TButton;

    // -- Timers --
    TmrPoll: TTimer;          // fires to start poll thread
    TmrWorkCheck: TTimer;     // 100ms - checks if poll/send threads are done
    TmrDebounce: TTimer;      // 150ms - debounces slider sends

    // -- Discovery --
    FDiscoverThread: TDiscoverThread;
    TmrScanCheck: TTimer;

    // -- Background poll/send --
    FPollThread: TPollThread;
    FSendThread: TSendThread;
    FSendGen: integer;         // increments on every send — polls check this
    FSendCooldown: QWord;      // tick count — don't start polls until this time
    FLastOnlineCount: integer; // for status message dedup
    // Pending send: if user changes controls while a send is in-flight
    FPendingSend: boolean;
    FPendOn: boolean;
    FPendBright: integer;
    FPendTemp: integer;

    procedure BuildUI;
    procedure Status(const Msg: string; Err: boolean = False);
    procedure RefreshList;
    procedure SyncControlsToSelected;
    procedure SendToTargets(AOn: boolean; ABright, ATemp: integer);
    procedure EvDebounceTimer(Sender: TObject);
    procedure StartSend(AOn: boolean; ABright, ATemp: integer);
    procedure OnSendFinished;
    procedure StartPoll;
    procedure OnPollFinished;
    function Sel: integer;
    procedure ConnectOne(Idx: integer);
    procedure DoSave;
    procedure OnDiscoverFinished;
    procedure EvScanCheckTimer(Sender: TObject);
    procedure EvWorkCheckTimer(Sender: TObject);

    // -- Events --
    procedure EvCreate(Sender: TObject);
    procedure EvClose(Sender: TObject; var CA: TCloseAction);
    procedure EvKey(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure EvListSelect(Sender: TObject; User: boolean);
    procedure EvAdd(Sender: TObject);
    procedure EvRemove(Sender: TObject);
    procedure EvRename(Sender: TObject);
    procedure EvAvahi(Sender: TObject);
    procedure EvScanNet(Sender: TObject);
    procedure EvCancelScan(Sender: TObject);
    procedure EvConnectAll(Sender: TObject);
    procedure EvClearAll(Sender: TObject);
    procedure EvLinked(Sender: TObject);
    procedure EvBtnOn(Sender: TObject);
    procedure EvBtnOff(Sender: TObject);
    procedure EvBtnToggle(Sender: TObject);
    procedure EvBrightChange(Sender: TObject);
    procedure EvTempChange(Sender: TObject);
    procedure EvPresetWarm(Sender: TObject);
    procedure EvPresetNeutral(Sender: TObject);
    procedure EvPresetCool(Sender: TObject);
    procedure EvPresetMax(Sender: TObject);
    procedure EvPollTimer(Sender: TObject);
  public
    constructor Create(AOwner: TComponent); override;
  end;

var
  MainForm: TMainForm;

implementation

{ TDiscoverThread }

constructor TDiscoverThread.Create(AMode: TDiscoverMode);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FMode := AMode;
  FDone := 0;
  SetLength(FLights, 0);
end;

procedure TDiscoverThread.Execute;
begin
  try
    case FMode of
      dmAvahi:   FLights := LM_DiscoverAvahi(@CancellationRequested);
      dmSubnet:  FLights := LM_ScanSubnet(@CancellationRequested);
    end;
  except
  end;
  InterLockedExchange(FDone, 1);
end;

function TDiscoverThread.GetDone: boolean;
begin
  Result := InterLockedCompareExchange(FDone, 0, 0) <> 0;
end;

function TDiscoverThread.GetCancelled: boolean;
begin
  Result := Terminated;
end;

function TDiscoverThread.CancellationRequested: boolean;
begin
  Result := Terminated;
end;

{ TPollThread }

constructor TPollThread.Create(const ATargets: array of TPollTarget);
var
  I: integer;
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FDone := 0;
  SetLength(FTargets, Length(ATargets));
  SetLength(FResults, Length(ATargets));
  for I := 0 to High(ATargets) do
  begin
    FTargets[I] := ATargets[I];
    FResults[I].Online := False;
  end;
end;

procedure TPollThread.Execute;
var
  I: integer;
  St: TLightState;
begin
  try
    for I := 0 to High(FTargets) do
    begin
      if Terminated then Break;
      St := LM_FetchState(FTargets[I].Address, FTargets[I].Port);
      FResults[I].Online := St.Online;
      FResults[I].IsOn := St.IsOn;
      FResults[I].Brightness := St.Brightness;
      FResults[I].Temperature := St.Temperature;
    end;
  except
  end;
  InterLockedExchange(FDone, 1);
end;

function TPollThread.GetDone: boolean;
begin
  Result := InterLockedCompareExchange(FDone, 0, 0) <> 0;
end;

function TPollThread.ResultCount: integer;
begin
  Result := Length(FResults);
end;

function TPollThread.GetResult(I: integer): TPollResult;
begin
  Result := FResults[I];
end;

{ TSendThread }

constructor TSendThread.Create(const ATargets: array of TSendTarget;
  AOn: boolean; ABright, ATemp: integer);
var
  I: integer;
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FDone := 0;
  FIsOn := AOn;
  FBright := ABright;
  FTemp := ATemp;
  SetLength(FTargets, Length(ATargets));
  SetLength(FResults, Length(ATargets));
  for I := 0 to High(ATargets) do
  begin
    FTargets[I] := ATargets[I];
    FResults[I].Success := False;
  end;
end;

procedure TSendThread.Execute;
var
  I: integer;
begin
  try
    for I := 0 to High(FTargets) do
    begin
      if Terminated then Break;
      FResults[I].Success := LM_SendState(
        FTargets[I].Address, FTargets[I].Port,
        FIsOn, FBright, FTemp);
    end;
  except
  end;
  InterLockedExchange(FDone, 1);
end;

function TSendThread.GetDone: boolean;
begin
  Result := InterLockedCompareExchange(FDone, 0, 0) <> 0;
end;

function TSendThread.ResultCount: integer;
begin
  Result := Length(FResults);
end;

function TSendThread.GetResult(I: integer): TSendResult;
begin
  Result := FResults[I];
end;

{ TMainForm }

constructor TMainForm.Create(AOwner: TComponent);
begin
  inherited CreateNew(AOwner);
  OnCreate := @EvCreate;
end;

procedure TMainForm.EvCreate(Sender: TObject);
var
  W, H: integer;
begin
  FUpdating := False;
  FDiscoverThread := nil;
  FPollThread := nil;
  FSendThread := nil;
  FPendingSend := False;
  FSendCooldown := 0;
  FSendGen := 0;
  FLastOnlineCount := -1;

  FConfig := TAppConfig.Create;
  FConfig.Load;

  Caption := 'Elgato Light Controller';

  // Get primary monitor dimensions (Screen.Width/Height spans ALL monitors)
  W := FConfig.WinWidth;
  H := FConfig.WinHeight;
  if W < 640 then W := 640;
  if H < 560 then H := 560;
  // Cap to reasonable maximums - Screen.Width is multi-monitor combined
  if W > 1200 then W := 1200;
  if H > 900 then H := 900;
  // Also clamp to primary monitor if available
  if (Screen.MonitorCount > 0) then
  begin
    if W > Screen.Monitors[0].Width - 50 then
      W := Screen.Monitors[0].Width - 50;
    if H > Screen.Monitors[0].Height - 80 then
      H := Screen.Monitors[0].Height - 80;
  end;
  Width := W;
  Height := H;

  // Clamp window position to primary monitor
  if (FConfig.WinLeft >= 0) and (FConfig.WinTop >= 0) and
     (Screen.MonitorCount > 0) and
     (FConfig.WinLeft < Screen.Monitors[0].Width - 100) and
     (FConfig.WinTop < Screen.Monitors[0].Height - 100) then
  begin
    Position := poDesigned;
    Left := FConfig.WinLeft;
    Top := FConfig.WinTop;
  end
  else
    Position := poScreenCenter;

  Constraints.MinWidth := 640;
  Constraints.MinHeight := 600;
  KeyPreview := True;
  OnClose := @EvClose;
  OnKeyDown := @EvKey;

  SetLength(FOnline, FConfig.Count);

  BuildUI;

  // -- Poll timer --
  TmrPoll := TTimer.Create(Self);
  TmrPoll.Interval := FConfig.PollInterval;
  TmrPoll.OnTimer := @EvPollTimer;
  TmrPoll.Enabled := True;

  // -- Scan check timer (checks if discover thread finished) --
  TmrScanCheck := TTimer.Create(Self);
  TmrScanCheck.Interval := 200;
  TmrScanCheck.OnTimer := @EvScanCheckTimer;
  TmrScanCheck.Enabled := False;

  // -- Work check timer (checks poll/send thread completion) --
  TmrWorkCheck := TTimer.Create(Self);
  TmrWorkCheck.Interval := 100;
  TmrWorkCheck.OnTimer := @EvWorkCheckTimer;
  TmrWorkCheck.Enabled := True;

  // -- Debounce timer (batches rapid slider changes into one send) --
  TmrDebounce := TTimer.Create(Self);
  TmrDebounce.Interval := 150;
  TmrDebounce.OnTimer := @EvDebounceTimer;
  TmrDebounce.Enabled := False;

  RefreshList;
  if LstLights.Count > 0 then
    LstLights.ItemIndex := 0;
  SyncControlsToSelected;

  if FConfig.Count = 0 then
    Status('No lights saved. Add manually or click Discover / Scan Network.')
  else
    Status(IntToStr(FConfig.Count) + ' light(s) loaded from config.');
end;

procedure TMainForm.EvClose(Sender: TObject; var CA: TCloseAction);
var
  DT: TDiscoverThread;
  PT: TPollThread;
  ST: TSendThread;
begin
  TmrPoll.Enabled := False;
  TmrScanCheck.Enabled := False;
  TmrWorkCheck.Enabled := False;
  TmrDebounce.Enabled := False;

  // Cancel discover thread
  if FDiscoverThread <> nil then
  begin
    DT := FDiscoverThread;
    FDiscoverThread := nil;
    DT.Terminate;
    Application.ProcessMessages;
    CheckSynchronize(0);
    try DT.WaitFor; except end;
    DT.Free;
  end;

  // Clean up poll thread
  if FPollThread <> nil then
  begin
    PT := FPollThread;
    FPollThread := nil;
    PT.Terminate;
    Application.ProcessMessages;
    CheckSynchronize(0);
    try PT.WaitFor; except end;
    PT.Free;
  end;

  // Clean up send thread
  if FSendThread <> nil then
  begin
    ST := FSendThread;
    FSendThread := nil;
    ST.Terminate;
    Application.ProcessMessages;
    CheckSynchronize(0);
    try ST.WaitFor; except end;
    ST.Free;
  end;

  FConfig.WinLeft := Left;
  FConfig.WinTop := Top;
  FConfig.WinWidth := Width;
  FConfig.WinHeight := Height;
  FConfig.LinkedMode := ChkLinked.Checked;
  DoSave;
  FConfig.Free;
end;

procedure TMainForm.BuildUI;
var
  Y: integer;
begin
  // ═══════════ TOP BANNER ═══════════
  PnlTop := TPanel.Create(Self);
  PnlTop.Parent := Self;
  PnlTop.Align := alTop;
  PnlTop.Height := 52;
  PnlTop.BevelOuter := bvNone;
  PnlTop.Color := RGBToColor(35, 35, 40);

  LblTitle := TLabel.Create(Self);
  LblTitle.Parent := PnlTop;
  LblTitle.Caption := 'Elgato Light Controller';
  LblTitle.Font.Size := 14;
  LblTitle.Font.Style := [fsBold];
  LblTitle.Font.Color := clWhite;
  LblTitle.Left := 14;
  LblTitle.Top := 4;

  LblStatus := TLabel.Create(Self);
  LblStatus.Parent := PnlTop;
  LblStatus.Caption := '';
  LblStatus.Font.Size := 9;
  LblStatus.Font.Color := RGBToColor(170, 170, 170);
  LblStatus.Left := 14;
  LblStatus.Top := 30;
  LblStatus.AutoSize := True;

  // ═══════════ LEFT PANEL ═══════════
  PnlLeft := TPanel.Create(Self);
  PnlLeft.Parent := Self;
  PnlLeft.Align := alLeft;
  PnlLeft.Width := 240;
  PnlLeft.BevelOuter := bvNone;
  PnlLeft.BorderSpacing.Left := 8;
  PnlLeft.BorderSpacing.Top := 4;
  PnlLeft.BorderSpacing.Bottom := 8;

  LblLights := TLabel.Create(Self);
  LblLights.Parent := PnlLeft;
  LblLights.Caption := 'Saved Lights';
  LblLights.Font.Size := 11;
  LblLights.Font.Style := [fsBold];
  LblLights.Left := 4; LblLights.Top := 4;

  LstLights := TListBox.Create(Self);
  LstLights.Parent := PnlLeft;
  LstLights.Left := 4; LstLights.Top := 28;
  LstLights.Width := 228; LstLights.Height := 210;
  LstLights.OnSelectionChange := @EvListSelect;

  Y := 246;
  BtnAdd := TButton.Create(Self);
  BtnAdd.Parent := PnlLeft; BtnAdd.Caption := 'Add...';
  BtnAdd.Left := 4; BtnAdd.Top := Y; BtnAdd.Width := 72; BtnAdd.Height := 26;
  BtnAdd.OnClick := @EvAdd;

  BtnRemove := TButton.Create(Self);
  BtnRemove.Parent := PnlLeft; BtnRemove.Caption := 'Remove';
  BtnRemove.Left := 80; BtnRemove.Top := Y; BtnRemove.Width := 72; BtnRemove.Height := 26;
  BtnRemove.OnClick := @EvRemove;

  BtnRename := TButton.Create(Self);
  BtnRename.Parent := PnlLeft; BtnRename.Caption := 'Rename';
  BtnRename.Left := 156; BtnRename.Top := Y; BtnRename.Width := 76; BtnRename.Height := 26;
  BtnRename.OnClick := @EvRename;

  Y := Y + 34;
  BtnAvahi := TButton.Create(Self);
  BtnAvahi.Parent := PnlLeft; BtnAvahi.Caption := 'Discover (Avahi)';
  BtnAvahi.Left := 4; BtnAvahi.Top := Y; BtnAvahi.Width := 228; BtnAvahi.Height := 28;
  BtnAvahi.OnClick := @EvAvahi;

  Y := Y + 32;
  BtnScanNet := TButton.Create(Self);
  BtnScanNet.Parent := PnlLeft; BtnScanNet.Caption := 'Scan Local Network';
  BtnScanNet.Left := 4; BtnScanNet.Top := Y; BtnScanNet.Width := 228; BtnScanNet.Height := 28;
  BtnScanNet.OnClick := @EvScanNet;

  Y := Y + 32;
  BtnCancelScan := TButton.Create(Self);
  BtnCancelScan.Parent := PnlLeft; BtnCancelScan.Caption := 'Cancel Scan';
  BtnCancelScan.Left := 4; BtnCancelScan.Top := Y; BtnCancelScan.Width := 228; BtnCancelScan.Height := 28;
  BtnCancelScan.OnClick := @EvCancelScan;
  BtnCancelScan.Enabled := False;

  Y := Y + 36;
  BtnConnectAll := TButton.Create(Self);
  BtnConnectAll.Parent := PnlLeft; BtnConnectAll.Caption := 'Connect All (Ctrl+R)';
  BtnConnectAll.Left := 4; BtnConnectAll.Top := Y; BtnConnectAll.Width := 228; BtnConnectAll.Height := 28;
  BtnConnectAll.OnClick := @EvConnectAll;

  Y := Y + 32;
  BtnClearAll := TButton.Create(Self);
  BtnClearAll.Parent := PnlLeft; BtnClearAll.Caption := 'Clear All Lights';
  BtnClearAll.Left := 4; BtnClearAll.Top := Y; BtnClearAll.Width := 228; BtnClearAll.Height := 28;
  BtnClearAll.OnClick := @EvClearAll;

  Y := Y + 36;
  ChkLinked := TCheckBox.Create(Self);
  ChkLinked.Parent := PnlLeft;
  ChkLinked.Caption := 'Link all (control together)';
  ChkLinked.Left := 4; ChkLinked.Top := Y; ChkLinked.Width := 228;
  ChkLinked.Checked := FConfig.LinkedMode;
  ChkLinked.OnChange := @EvLinked;

  // ═══════════ RIGHT PANEL ═══════════
  PnlRight := TPanel.Create(Self);
  PnlRight.Parent := Self;
  PnlRight.Align := alClient;
  PnlRight.BevelOuter := bvNone;
  PnlRight.BorderSpacing.Around := 8;

  LblInfo := TLabel.Create(Self);
  LblInfo.Parent := PnlRight;
  LblInfo.Caption := 'Select a light';
  LblInfo.Font.Size := 10;
  LblInfo.Left := 8; LblInfo.Top := 4; LblInfo.AutoSize := True;

  Y := 30;

  // -- Power --
  GrpPower := TGroupBox.Create(Self);
  GrpPower.Parent := PnlRight;
  GrpPower.Left := 8; GrpPower.Top := Y;
  GrpPower.Width := 410; GrpPower.Height := 74;
  GrpPower.Caption := ' Power ';

  BtnOn := TButton.Create(Self);
  BtnOn.Parent := GrpPower; BtnOn.Caption := 'On';
  BtnOn.Left := 10; BtnOn.Top := 24; BtnOn.Width := 120; BtnOn.Height := 32;
  BtnOn.OnClick := @EvBtnOn;

  BtnOff := TButton.Create(Self);
  BtnOff.Parent := GrpPower; BtnOff.Caption := 'Off';
  BtnOff.Left := 138; BtnOff.Top := 24; BtnOff.Width := 120; BtnOff.Height := 32;
  BtnOff.OnClick := @EvBtnOff;

  BtnToggle := TButton.Create(Self);
  BtnToggle.Parent := GrpPower; BtnToggle.Caption := 'Toggle (Ctrl+T)';
  BtnToggle.Left := 266; BtnToggle.Top := 24; BtnToggle.Width := 130; BtnToggle.Height := 32;
  BtnToggle.OnClick := @EvBtnToggle;

  Y := Y + 84;

  // -- Brightness --
  GrpBright := TGroupBox.Create(Self);
  GrpBright.Parent := PnlRight;
  GrpBright.Left := 8; GrpBright.Top := Y;
  GrpBright.Width := 410; GrpBright.Height := 76;
  GrpBright.Caption := ' Brightness (Ctrl+Up/Down) ';

  TrkBright := TTrackBar.Create(Self);
  TrkBright.Parent := GrpBright;
  TrkBright.Left := 10; TrkBright.Top := 22;
  TrkBright.Width := 320;
  TrkBright.Min := 0; TrkBright.Max := 100; TrkBright.Position := 50;
  TrkBright.TickStyle := tsNone;
  TrkBright.OnChange := @EvBrightChange;

  LblBrightVal := TLabel.Create(Self);
  LblBrightVal.Parent := GrpBright;
  LblBrightVal.Caption := '50%';
  LblBrightVal.Font.Size := 12; LblBrightVal.Font.Style := [fsBold];
  LblBrightVal.Left := 340; LblBrightVal.Top := 26;

  Y := Y + 86;

  // -- Temperature --
  GrpTemp := TGroupBox.Create(Self);
  GrpTemp.Parent := PnlRight;
  GrpTemp.Left := 8; GrpTemp.Top := Y;
  GrpTemp.Width := 410; GrpTemp.Height := 112;
  GrpTemp.Caption := ' Color Temperature (Ctrl+Left/Right) ';

  TrkTemp := TTrackBar.Create(Self);
  TrkTemp.Parent := GrpTemp;
  TrkTemp.Left := 10; TrkTemp.Top := 22;
  TrkTemp.Width := 320;
  TrkTemp.Min := 143; TrkTemp.Max := 344; TrkTemp.Position := 200;
  TrkTemp.TickStyle := tsNone;
  TrkTemp.OnChange := @EvTempChange;

  LblTempVal := TLabel.Create(Self);
  LblTempVal.Parent := GrpTemp;
  LblTempVal.Caption := '5000K';
  LblTempVal.Font.Size := 12; LblTempVal.Font.Style := [fsBold];
  LblTempVal.Left := 340; LblTempVal.Top := 26;

  LblCool := TLabel.Create(Self);
  LblCool.Parent := GrpTemp; LblCool.Caption := 'Cool (7000K)';
  LblCool.Font.Size := 8; LblCool.Left := 10; LblCool.Top := 68;

  LblWarm := TLabel.Create(Self);
  LblWarm.Parent := GrpTemp; LblWarm.Caption := 'Warm (2900K)';
  LblWarm.Font.Size := 8; LblWarm.Left := 286; LblWarm.Top := 68;

  Y := Y + 122;

  // -- Presets --
  GrpPresets := TGroupBox.Create(Self);
  GrpPresets.Parent := PnlRight;
  GrpPresets.Left := 8; GrpPresets.Top := Y;
  GrpPresets.Width := 410; GrpPresets.Height := 74;
  GrpPresets.Caption := ' Presets ';

  BtnPWarm := TButton.Create(Self);
  BtnPWarm.Parent := GrpPresets; BtnPWarm.Caption := 'Warm';
  BtnPWarm.Hint := '3200K 60%'; BtnPWarm.ShowHint := True;
  BtnPWarm.Left := 10; BtnPWarm.Top := 24; BtnPWarm.Width := 92; BtnPWarm.Height := 32;
  BtnPWarm.OnClick := @EvPresetWarm;

  BtnPNeutral := TButton.Create(Self);
  BtnPNeutral.Parent := GrpPresets; BtnPNeutral.Caption := 'Neutral';
  BtnPNeutral.Hint := '5000K 70%'; BtnPNeutral.ShowHint := True;
  BtnPNeutral.Left := 108; BtnPNeutral.Top := 24; BtnPNeutral.Width := 92; BtnPNeutral.Height := 32;
  BtnPNeutral.OnClick := @EvPresetNeutral;

  BtnPCool := TButton.Create(Self);
  BtnPCool.Parent := GrpPresets; BtnPCool.Caption := 'Cool';
  BtnPCool.Hint := '6500K 70%'; BtnPCool.ShowHint := True;
  BtnPCool.Left := 206; BtnPCool.Top := 24; BtnPCool.Width := 92; BtnPCool.Height := 32;
  BtnPCool.OnClick := @EvPresetCool;

  BtnPMax := TButton.Create(Self);
  BtnPMax.Parent := GrpPresets; BtnPMax.Caption := 'Max Bright';
  BtnPMax.Hint := '5000K 100%'; BtnPMax.ShowHint := True;
  BtnPMax.Left := 304; BtnPMax.Top := 24; BtnPMax.Width := 92; BtnPMax.Height := 32;
  BtnPMax.OnClick := @EvPresetMax;
end;

// ═══════════════════════════════════════
// Helpers
// ═══════════════════════════════════════

procedure TMainForm.Status(const Msg: string; Err: boolean);
begin
  LblStatus.Caption := Msg;
  if Err then
    LblStatus.Font.Color := RGBToColor(255, 90, 90)
  else
    LblStatus.Font.Color := RGBToColor(90, 230, 90);
end;

function TMainForm.Sel: integer;
begin
  Result := LstLights.ItemIndex;
end;

procedure TMainForm.RefreshList;
var
  I: integer;
  Lc: TLightConfig;
  S, St: string;
  Prev: integer;
begin
  Prev := LstLights.ItemIndex;
  LstLights.Items.BeginUpdate;
  try
    LstLights.Items.Clear;
    for I := 0 to FConfig.Count - 1 do
    begin
      Lc := FConfig.Lights[I];
      if (I <= High(FOnline)) and FOnline[I] then
      begin
        if Lc.LastOn then St := 'ON' else St := 'OFF';
        S := Format('%s [%s] %d%% %dK  (%s)',
          [Lc.Name, St, Lc.LastBrightness,
           MiredsToKelvin(Lc.LastTemperature), Lc.Address]);
      end
      else
        S := Format('%s (offline)  %s', [Lc.Name, Lc.Address]);
      LstLights.Items.Add(S);
    end;
  finally
    LstLights.Items.EndUpdate;
  end;
  if (Prev >= 0) and (Prev < LstLights.Count) then
    LstLights.ItemIndex := Prev
  else if LstLights.Count > 0 then
    LstLights.ItemIndex := 0;
end;

procedure TMainForm.SyncControlsToSelected;
var
  Idx: integer;
  Lc: TLightConfig;
  Ok: boolean;
begin
  Idx := Sel;
  Ok := (Idx >= 0) and (Idx < FConfig.Count);
  BtnOn.Enabled := Ok;
  BtnOff.Enabled := Ok;
  BtnToggle.Enabled := Ok;
  TrkBright.Enabled := Ok;
  TrkTemp.Enabled := Ok;
  BtnPWarm.Enabled := Ok;
  BtnPNeutral.Enabled := Ok;
  BtnPCool.Enabled := Ok;
  BtnPMax.Enabled := Ok;
  BtnRemove.Enabled := Ok;
  BtnRename.Enabled := Ok;

  if not Ok then
  begin
    LblInfo.Caption := 'No light selected';
    Exit;
  end;

  Lc := FConfig.Lights[Idx];
  if ChkLinked.Checked then
    LblInfo.Caption := 'Controlling ALL lights (linked)'
  else
    LblInfo.Caption := Format('Controlling: %s (%s:%d)',
      [Lc.Name, Lc.Address, Lc.Port]);

  // Don't overwrite sliders if user is actively interacting or a send
  // is in progress — the sliders hold the user's intended values
  if (FSendThread <> nil) or (GetTickCount64 < FSendCooldown) or
     TmrDebounce.Enabled or TrkBright.Focused or TrkTemp.Focused then
    Exit;

  FUpdating := True;
  try
    TrkBright.Position := Lc.LastBrightness;
    LblBrightVal.Caption := IntToStr(Lc.LastBrightness) + '%';
    TrkTemp.Position := Lc.LastTemperature;
    LblTempVal.Caption := IntToStr(MiredsToKelvin(Lc.LastTemperature)) + 'K';
  finally
    FUpdating := False;
  end;
end;

procedure TMainForm.ConnectOne(Idx: integer);
var
  Lc: TLightConfig;
  St: TLightState;
begin
  if (Idx < 0) or (Idx >= FConfig.Count) then Exit;
  Lc := FConfig.Lights[Idx];
  St := LM_FetchState(Lc.Address, Lc.Port);
  // Grow FOnline if needed
  if Idx > High(FOnline) then
    SetLength(FOnline, Idx + 1);
  FOnline[Idx] := St.Online;
  if St.Online then
    FConfig.UpdateState(Idx, St.IsOn, St.Brightness, St.Temperature);
end;

procedure TMainForm.SendToTargets(AOn: boolean; ABright, ATemp: integer);
begin
  // If a send is already in-flight, queue this one as pending
  if FSendThread <> nil then
  begin
    FPendingSend := True;
    FPendOn := AOn;
    FPendBright := ABright;
    FPendTemp := ATemp;
    Exit;
  end;
  StartSend(AOn, ABright, ATemp);
end;

procedure TMainForm.StartSend(AOn: boolean; ABright, ATemp: integer);
var
  Targets: array of TSendTarget;
  I: integer;
  Lc: TLightConfig;
begin
  if ChkLinked.Checked then
  begin
    SetLength(Targets, FConfig.Count);
    for I := 0 to FConfig.Count - 1 do
    begin
      Lc := FConfig.Lights[I];
      Targets[I].Address := Lc.Address;
      Targets[I].Port := Lc.Port;
    end;
  end
  else
  begin
    I := Sel;
    if (I < 0) or (I >= FConfig.Count) then Exit;
    Lc := FConfig.Lights[I];
    SetLength(Targets, 1);
    Targets[0].Address := Lc.Address;
    Targets[0].Port := Lc.Port;
  end;

  if Length(Targets) = 0 then Exit;

  FSendThread := TSendThread.Create(Targets, AOn, ABright, ATemp);
  FSendThread.Linked := ChkLinked.Checked;
  FSendThread.SelIdx := Sel;
  Inc(FSendGen);  // mark all in-flight polls as stale
  FSendCooldown := GetTickCount64 + 2000;
  FSendThread.Start;
end;

procedure TMainForm.OnSendFinished;
var
  I, SelI: integer;
  Lc: TLightConfig;
  SR: TSendResult;
  WasLinked: boolean;
  WasOn: boolean;
  WasBright, WasTemp: integer;
begin
  if FSendThread = nil then Exit;

  // Read context from thread
  WasLinked := FSendThread.Linked;
  SelI := FSendThread.SelIdx;
  WasOn := FSendThread.IsOn;
  WasBright := FSendThread.Bright;
  WasTemp := FSendThread.Temp;

  if WasLinked then
  begin
    for I := 0 to FSendThread.ResultCount - 1 do
    begin
      SR := FSendThread.GetResult(I);
      if I > High(FOnline) then SetLength(FOnline, I + 1);
      FOnline[I] := SR.Success;
      if SR.Success then
        FConfig.UpdateState(I, WasOn, WasBright, WasTemp);
    end;
    if WasOn then
      Status(Format('All — ON %d%% %dK', [WasBright, MiredsToKelvin(WasTemp)]))
    else
      Status('All — OFF');
  end
  else
  begin
    if (SelI >= 0) and (SelI < FConfig.Count) and
       (FSendThread.ResultCount > 0) then
    begin
      SR := FSendThread.GetResult(0);
      if SelI > High(FOnline) then SetLength(FOnline, SelI + 1);
      FOnline[SelI] := SR.Success;
      if SR.Success then
      begin
        FConfig.UpdateState(SelI, WasOn, WasBright, WasTemp);
        Lc := FConfig.Lights[SelI];
        if WasOn then
          Status(Format('%s — ON %d%% %dK',
            [Lc.Name, WasBright, MiredsToKelvin(WasTemp)]))
        else
          Status(Lc.Name + ' — OFF');
      end
      else
        Status('Failed: ' + FConfig.Lights[SelI].Name, True);
    end;
  end;

  // Clean up thread — same pattern as discovery thread
  Application.ProcessMessages;
  CheckSynchronize(0);
  try FSendThread.WaitFor; except end;
  FSendThread.Free;
  FSendThread := nil;

  // Reset cooldown — give light time to settle before next poll
  FSendCooldown := GetTickCount64 + 1500;

  RefreshList;
  DoSave;

  // If another send was queued while this one ran, fire it now
  if FPendingSend then
  begin
    FPendingSend := False;
    StartSend(FPendOn, FPendBright, FPendTemp);
  end;
end;

procedure TMainForm.DoSave;
begin
  FConfig.Save;
end;

// ═══════════════════════════════════════
// Discovery - timer checks if thread finished
// ═══════════════════════════════════════

procedure TMainForm.EvScanCheckTimer(Sender: TObject);
begin
  if FDiscoverThread = nil then
  begin
    TmrScanCheck.Enabled := False;
    Exit;
  end;
  // Check our own Done flag, not TThread.Finished
  if FDiscoverThread.Done then
  begin
    TmrScanCheck.Enabled := False;
    OnDiscoverFinished;
  end;
end;

procedure TMainForm.OnDiscoverFinished;
var
  I, Added: integer;
  FL: TFoundLight;
  WasCancelled: boolean;
  FoundCount: integer;
  DT: TDiscoverThread;
begin
  if FDiscoverThread = nil then Exit;

  // Grab reference and detach immediately
  DT := FDiscoverThread;
  FDiscoverThread := nil;

  // Copy results before touching the thread object further
  Added := 0;
  FoundCount := Length(DT.Lights);
  WasCancelled := DT.Cancelled;

  for I := 0 to FoundCount - 1 do
  begin
    FL := DT.Lights[I];
    if FConfig.FindByAddress(FL.Address) < 0 then
    begin
      FConfig.AddLight(FL.DisplayName, FL.Address, FL.Port);
      Inc(Added);
    end;
  end;

  // Now clean up the thread.
  // CRITICAL: FPC's thread wrapper calls Synchronize internally after
  // Execute returns. We must process pending Synchronize calls before
  // WaitFor, otherwise WaitFor deadlocks waiting for the thread while
  // the thread is waiting for Synchronize to be processed by us.
  Application.ProcessMessages;
  CheckSynchronize(0);
  try
    DT.WaitFor;
  except
  end;
  DT.Free;

  // Grow FOnline
  SetLength(FOnline, FConfig.Count);

  if Added > 0 then
  begin
    Status(Format('Found %d new light(s). Total: %d', [Added, FConfig.Count]));
    DoSave;
  end
  else if WasCancelled then
    Status(Format('Scan cancelled. %d light(s) found before cancel.', [FoundCount]))
  else if FoundCount > 0 then
    Status(Format('Found %d light(s), all already saved.', [FoundCount]))
  else
    Status('No lights found on network.', True);

  RefreshList;
  SyncControlsToSelected;

  BtnAvahi.Enabled := True;
  BtnScanNet.Enabled := True;
  BtnCancelScan.Enabled := False;
  TmrPoll.Enabled := True;
end;

// ═══════════════════════════════════════
// Poll timer — reads light state periodically
// ═══════════════════════════════════════

procedure TMainForm.EvPollTimer(Sender: TObject);
begin
  if FPollThread <> nil then Exit;     // poll already running
  if FSendThread <> nil then Exit;     // send in-flight, don't poll
  if FDiscoverThread <> nil then Exit; // scan running
  if FConfig.Count = 0 then Exit;
  // Don't poll while user is interacting with sliders
  if TrkBright.Focused or TrkTemp.Focused then
  begin
    FSendCooldown := GetTickCount64 + 1500;  // reset cooldown on release
    Exit;
  end;
  if GetTickCount64 < FSendCooldown then Exit;  // cooldown after send/interaction
  StartPoll;
end;

procedure TMainForm.StartPoll;
var
  Targets: array of TPollTarget;
  I: integer;
  Lc: TLightConfig;
begin
  if FPollThread <> nil then Exit;
  SetLength(Targets, FConfig.Count);
  for I := 0 to FConfig.Count - 1 do
  begin
    Lc := FConfig.Lights[I];
    Targets[I].Address := Lc.Address;
    Targets[I].Port := Lc.Port;
  end;
  FPollThread := TPollThread.Create(Targets);
  FPollThread.SendGen := FSendGen;  // snapshot — discard results if this changes
  FPollThread.Start;
end;

procedure TMainForm.OnPollFinished;
var
  I, OkCnt: integer;
  PR: TPollResult;
  Lc: TLightConfig;
  StateChanged: boolean;
  ValuesStale: boolean;
begin
  if FPollThread = nil then Exit;

  // Values are stale if a send happened since this poll started
  ValuesStale := (FPollThread.SendGen <> FSendGen) or
                 (GetTickCount64 < FSendCooldown);

  StateChanged := False;
  for I := 0 to FPollThread.ResultCount - 1 do
  begin
    if I >= FConfig.Count then Break;
    PR := FPollThread.GetResult(I);

    // ALWAYS update online/offline status — never stale
    if I > High(FOnline) then SetLength(FOnline, I + 1);
    FOnline[I] := PR.Online;

    // Only update brightness/temp/on if poll is fresh
    if PR.Online and (not ValuesStale) then
    begin
      Lc := FConfig.Lights[I];
      if (PR.IsOn <> Lc.LastOn) or
         (PR.Brightness <> Lc.LastBrightness) or
         (PR.Temperature <> Lc.LastTemperature) then
      begin
        FConfig.UpdateState(I, PR.IsOn, PR.Brightness, PR.Temperature);
        StateChanged := True;
      end;
    end;
  end;

  // Clean up thread — same pattern as discovery thread
  Application.ProcessMessages;
  CheckSynchronize(0);
  try FPollThread.WaitFor; except end;
  FPollThread.Free;
  FPollThread := nil;

  if StateChanged and (not ValuesStale) then
  begin
    RefreshList;
    SyncControlsToSelected;
    DoSave;
  end
  else
  begin
    // Just update online/offline in list without touching sliders
    FUpdating := True;
    try
      RefreshList;
    finally
      FUpdating := False;
    end;
  end;

  // Show connection summary only when online count changes
  OkCnt := 0;
  for I := 0 to High(FOnline) do
    if FOnline[I] then Inc(OkCnt);
  if (FConfig.Count > 0) and (OkCnt <> FLastOnlineCount) then
  begin
    FLastOnlineCount := OkCnt;
    Status(Format('%d / %d lights online.', [OkCnt, FConfig.Count]));
  end;
end;

// ═══════════════════════════════════════
// Work check timer — polls for poll/send thread completion
// ═══════════════════════════════════════

procedure TMainForm.EvWorkCheckTimer(Sender: TObject);
begin
  // Check poll thread
  if (FPollThread <> nil) and FPollThread.Done then
    OnPollFinished;
  // Check send thread
  if (FSendThread <> nil) and FSendThread.Done then
    OnSendFinished;
end;

// ═══════════════════════════════════════
// Keyboard shortcuts
// ═══════════════════════════════════════

procedure TMainForm.EvKey(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  // Escape cancels an active scan
  if (Key = VK_ESCAPE) and (FDiscoverThread <> nil) then
  begin
    EvCancelScan(nil);
    Key := 0;
    Exit;
  end;
  if ssCtrl in Shift then
  begin
    case Key of
      VK_T: begin EvBtnToggle(nil); Key := 0; end;
      VK_UP: begin TrkBright.Position := TrkBright.Position + 5; Key := 0; end;
      VK_DOWN: begin TrkBright.Position := TrkBright.Position - 5; Key := 0; end;
      VK_RIGHT: begin TrkTemp.Position := TrkTemp.Position + 10; Key := 0; end;
      VK_LEFT: begin TrkTemp.Position := TrkTemp.Position - 10; Key := 0; end;
      VK_N: begin EvAdd(nil); Key := 0; end;
      VK_D: begin EvAvahi(nil); Key := 0; end;
      VK_R: begin EvConnectAll(nil); Key := 0; end;
    end;
  end;
end;

// ═══════════════════════════════════════
// Left panel events
// ═══════════════════════════════════════

procedure TMainForm.EvListSelect(Sender: TObject; User: boolean);
begin
  SyncControlsToSelected;
end;

procedure TMainForm.EvAdd(Sender: TObject);
var
  Addr, LightName: string;
begin
  Addr := InputBox('Add Light', 'IP address or hostname:', '192.168.1.100');
  if Addr = '' then Exit;
  if FConfig.FindByAddress(Addr) >= 0 then
  begin
    Status('Light already in list: ' + Addr, True);
    Exit;
  end;
  LightName := InputBox('Add Light', 'Friendly name:', 'Ring Light');
  if LightName = '' then LightName := 'Light';
  FConfig.AddLight(LightName, Addr, 9123);
  SetLength(FOnline, FConfig.Count);
  // Try to connect immediately and read state
  ConnectOne(FConfig.Count - 1);
  DoSave;
  RefreshList;
  LstLights.ItemIndex := FConfig.Count - 1;
  SyncControlsToSelected;
  Status('Added: ' + LightName + ' (' + Addr + ')');
end;

procedure TMainForm.EvRemove(Sender: TObject);
var
  I: integer;
  Lc: TLightConfig;
begin
  I := Sel;
  if (I < 0) or (I >= FConfig.Count) then Exit;
  Lc := FConfig.Lights[I];
  if MessageDlg('Remove Light',
    Format('Remove "%s" (%s) from the list?', [Lc.Name, Lc.Address]),
    mtConfirmation, [mbYes, mbNo], 0) = mrYes then
  begin
    FConfig.RemoveLight(I);
    SetLength(FOnline, FConfig.Count);
    DoSave;
    RefreshList;
    SyncControlsToSelected;
    Status('Removed: ' + Lc.Name);
  end;
end;

procedure TMainForm.EvRename(Sender: TObject);
var
  I: integer;
  Lc: TLightConfig;
  NewName: string;
begin
  I := Sel;
  if (I < 0) or (I >= FConfig.Count) then Exit;
  Lc := FConfig.Lights[I];
  NewName := InputBox('Rename Light', 'New name for ' + Lc.Name + ':', Lc.Name);
  if (NewName <> '') and (NewName <> Lc.Name) then
  begin
    Lc.Name := NewName;
    FConfig.Lights[I] := Lc;
    DoSave;
    RefreshList;
    SyncControlsToSelected;
  end;
end;

procedure TMainForm.EvAvahi(Sender: TObject);
begin
  if FDiscoverThread <> nil then Exit;

  // Check if avahi-browse is installed
  if not FileExists('/usr/bin/avahi-browse') and
     not FileExists('/usr/local/bin/avahi-browse') then
  begin
    Status('avahi-utils not installed. Run: sudo apt install avahi-utils', True);
    Exit;
  end;

  BtnAvahi.Enabled := False;
  BtnScanNet.Enabled := False;
  BtnCancelScan.Enabled := True;
  Status('Discovering via Avahi...');
  LblStatus.Font.Color := RGBToColor(255, 220, 80);
  Application.ProcessMessages;

  FDiscoverThread := TDiscoverThread.Create(dmAvahi);
  TmrPoll.Enabled := False;
  TmrScanCheck.Enabled := True;
  FDiscoverThread.Start;
end;

procedure TMainForm.EvScanNet(Sender: TObject);
var
  Desc: string;
begin
  if FDiscoverThread <> nil then Exit;
  Desc := LM_GetSubnetDescription;
  if Pos('Could not', Desc) > 0 then
  begin
    Status('Subnet scan failed: ' + Desc, True);
    Exit;
  end;
  BtnAvahi.Enabled := False;
  BtnScanNet.Enabled := False;
  BtnCancelScan.Enabled := True;
  Status('Scanning ' + Desc + ' ...');
  LblStatus.Font.Color := RGBToColor(255, 220, 80);
  Application.ProcessMessages;

  FDiscoverThread := TDiscoverThread.Create(dmSubnet);
  TmrPoll.Enabled := False;
  TmrScanCheck.Enabled := True;
  FDiscoverThread.Start;
end;

procedure TMainForm.EvCancelScan(Sender: TObject);
begin
  if FDiscoverThread <> nil then
  begin
    FDiscoverThread.Terminate;
    Status('Cancelling scan...');
    LblStatus.Font.Color := RGBToColor(255, 180, 80);
  end;
  BtnCancelScan.Enabled := False;
end;

procedure TMainForm.EvConnectAll(Sender: TObject);
begin
  if FConfig.Count = 0 then Exit;
  if FPollThread <> nil then Exit;
  Status('Connecting to all lights...');
  LblStatus.Font.Color := RGBToColor(255, 220, 80);
  SetLength(FOnline, FConfig.Count);
  StartPoll;  // non-blocking — OnPollFinished will update UI
end;

procedure TMainForm.EvClearAll(Sender: TObject);
begin
  if FConfig.Count = 0 then Exit;
  if MessageDlg('Clear All',
    'Remove all lights from the saved list?',
    mtConfirmation, [mbYes, mbNo], 0) = mrYes then
  begin
    FConfig.ClearLights;
    SetLength(FOnline, 0);
    DoSave;
    RefreshList;
    SyncControlsToSelected;
    Status('All lights cleared.');
  end;
end;

procedure TMainForm.EvLinked(Sender: TObject);
begin
  FConfig.LinkedMode := ChkLinked.Checked;
  SyncControlsToSelected;
end;

// ═══════════════════════════════════════
// Control events
// ═══════════════════════════════════════

procedure TMainForm.EvBtnOn(Sender: TObject);
var
  Lc: TLightConfig;
begin
  if Sel < 0 then Exit;
  Lc := FConfig.Lights[Sel];
  SendToTargets(True, Lc.LastBrightness, Lc.LastTemperature);
end;

procedure TMainForm.EvBtnOff(Sender: TObject);
var
  Lc: TLightConfig;
begin
  if Sel < 0 then Exit;
  Lc := FConfig.Lights[Sel];
  SendToTargets(False, Lc.LastBrightness, Lc.LastTemperature);
end;

procedure TMainForm.EvBtnToggle(Sender: TObject);
var
  Lc: TLightConfig;
begin
  if Sel < 0 then Exit;
  Lc := FConfig.Lights[Sel];
  SendToTargets(not Lc.LastOn, Lc.LastBrightness, Lc.LastTemperature);
end;

procedure TMainForm.EvBrightChange(Sender: TObject);
begin
  if FUpdating then Exit;
  FSendCooldown := GetTickCount64 + 1500;
  LblBrightVal.Caption := IntToStr(TrkBright.Position) + '%';
  if Sel < 0 then Exit;
  TmrDebounce.Enabled := False;
  TmrDebounce.Enabled := True;
end;

procedure TMainForm.EvTempChange(Sender: TObject);
begin
  if FUpdating then Exit;
  FSendCooldown := GetTickCount64 + 1500;
  LblTempVal.Caption := IntToStr(MiredsToKelvin(TrkTemp.Position)) + 'K';
  if Sel < 0 then Exit;
  TmrDebounce.Enabled := False;
  TmrDebounce.Enabled := True;
end;

procedure TMainForm.EvDebounceTimer(Sender: TObject);
var
  Lc: TLightConfig;
  I: integer;
begin
  TmrDebounce.Enabled := False;
  I := Sel;
  if (I < 0) or (I >= FConfig.Count) then Exit;
  Lc := FConfig.Lights[I];
  SendToTargets(Lc.LastOn, TrkBright.Position, TrkTemp.Position);
end;

procedure TMainForm.EvPresetWarm(Sender: TObject);
begin
  FUpdating := True;
  try
    TrkBright.Position := 60;
    LblBrightVal.Caption := '60%';
    TrkTemp.Position := KelvinToMireds(3200);
    LblTempVal.Caption := '3200K';
  finally
    FUpdating := False;
  end;
  SendToTargets(True, 60, KelvinToMireds(3200));
end;

procedure TMainForm.EvPresetNeutral(Sender: TObject);
begin
  FUpdating := True;
  try
    TrkBright.Position := 70;
    LblBrightVal.Caption := '70%';
    TrkTemp.Position := KelvinToMireds(5000);
    LblTempVal.Caption := '5000K';
  finally
    FUpdating := False;
  end;
  SendToTargets(True, 70, KelvinToMireds(5000));
end;

procedure TMainForm.EvPresetCool(Sender: TObject);
begin
  FUpdating := True;
  try
    TrkBright.Position := 70;
    LblBrightVal.Caption := '70%';
    TrkTemp.Position := KelvinToMireds(6500);
    LblTempVal.Caption := '6500K';
  finally
    FUpdating := False;
  end;
  SendToTargets(True, 70, KelvinToMireds(6500));
end;

procedure TMainForm.EvPresetMax(Sender: TObject);
begin
  FUpdating := True;
  try
    TrkBright.Position := 100;
    LblBrightVal.Caption := '100%';
    TrkTemp.Position := KelvinToMireds(5000);
    LblTempVal.Caption := '5000K';
  finally
    FUpdating := False;
  end;
  SendToTargets(True, 100, KelvinToMireds(5000));
end;

end.
