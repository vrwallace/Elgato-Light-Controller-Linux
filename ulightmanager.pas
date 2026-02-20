unit ulightmanager;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fphttpclient, fpjson, jsonparser, process;

type
  TLightState = record
    Online: boolean;
    IsOn: boolean;
    Brightness: integer;
    Temperature: integer;
  end;

  TLightInfo = record
    Online: boolean;
    ProductName: string;
    SerialNumber: string;
  end;

  TFoundLight = record
    Address: string;
    Port: integer;
    DisplayName: string;
  end;
  TFoundLightArray = array of TFoundLight;

function LM_FetchState(const Addr: string; Port: integer): TLightState;
function LM_FetchInfo(const Addr: string; Port: integer): TLightInfo;
function LM_SendState(const Addr: string; Port: integer;
  IsOn: boolean; Bright, Temp: integer): boolean;
function LM_DiscoverAvahi(CancelFlag: PBoolean = nil): TFoundLightArray;
function LM_ScanSubnet(CancelFlag: PBoolean = nil): TFoundLightArray;
function LM_GetLocalIP: string;
function LM_GetSubnetDescription: string;  // returns human-readable subnet info for debug
function MiredsToKelvin(M: integer): integer;
function KelvinToMireds(K: integer): integer;

implementation

function LURL(const Addr: string; Port: integer; const EP: string): string;
begin
  Result := 'http://' + Addr + ':' + IntToStr(Port) + '/elgato/' + EP;
end;

function LM_FetchState(const Addr: string; Port: integer): TLightState;
var
  H: TFPHTTPClient;
  R: string;
  J: TJSONData;
  A: TJSONArray;
  O: TJSONObject;
begin
  Result.Online := False;
  Result.IsOn := False;
  Result.Brightness := 50;
  Result.Temperature := 200;
  H := TFPHTTPClient.Create(nil);
  try
    H.ConnectTimeout := 2000;
    H.IOTimeout := 2000;
    try
      R := H.Get(LURL(Addr, Port, 'lights'));
      J := GetJSON(R);
      try
        A := J.FindPath('lights') as TJSONArray;
        if (A <> nil) and (A.Count > 0) then
        begin
          O := A.Items[0] as TJSONObject;
          Result.Online := True;
          Result.IsOn := O.Get('on', 0) = 1;
          Result.Brightness := O.Get('brightness', 50);
          Result.Temperature := O.Get('temperature', 200);
        end;
      finally
        J.Free;
      end;
    except
      Result.Online := False;
    end;
  finally
    H.Free;
  end;
end;

function LM_FetchInfo(const Addr: string; Port: integer): TLightInfo;
var
  H: TFPHTTPClient;
  R: string;
  J: TJSONData;
  O: TJSONObject;
begin
  Result.Online := False;
  Result.ProductName := '';
  Result.SerialNumber := '';
  H := TFPHTTPClient.Create(nil);
  try
    H.ConnectTimeout := 2000;
    H.IOTimeout := 2000;
    try
      R := H.Get(LURL(Addr, Port, 'accessory-info'));
      J := GetJSON(R);
      try
        O := J as TJSONObject;
        Result.Online := True;
        Result.ProductName := O.Get('productName', '');
        Result.SerialNumber := O.Get('serialNumber', '');
      finally
        J.Free;
      end;
    except
      Result.Online := False;
    end;
  finally
    H.Free;
  end;
end;

function LM_SendState(const Addr: string; Port: integer;
  IsOn: boolean; Bright, Temp: integer): boolean;
var
  H: TFPHTTPClient;
  Payload: string;
  RS, BS: TStringStream;
  OnV: integer;
begin
  Result := False;
  if IsOn then OnV := 1 else OnV := 0;
  if Bright < 0 then Bright := 0;
  if Bright > 100 then Bright := 100;
  if Temp < 143 then Temp := 143;
  if Temp > 344 then Temp := 344;
  Payload := Format(
    '{"numberOfLights":1,"lights":[{"on":%d,"brightness":%d,"temperature":%d}]}',
    [OnV, Bright, Temp]);
  H := TFPHTTPClient.Create(nil);
  RS := TStringStream.Create('');
  BS := TStringStream.Create(Payload);
  try
    H.ConnectTimeout := 2000;
    H.IOTimeout := 2000;
    H.AddHeader('Content-Type', 'application/json');
    H.RequestBody := BS;
    try
      H.Put(LURL(Addr, Port, 'lights'), RS);
      Result := True;
    except
      Result := False;
    end;
  finally
    BS.Free;
    RS.Free;
    H.Free;
  end;
end;

function LM_DiscoverAvahi(CancelFlag: PBoolean = nil): TFoundLightArray;
var
  P: TProcess;
  Out_: TStringList;
  Fields: TStringList;
  Buf: TMemoryStream;
  BytesRead: integer;
  TmpBuf: array[0..4095] of byte;
  Line, Addr, LName: string;
  LPort, I, Cnt: integer;
  Dup: boolean;
  J: integer;
begin
  Result := nil;
  Cnt := 0;
  Out_ := TStringList.Create;
  Buf := TMemoryStream.Create;
  P := TProcess.Create(nil);
  Fields := TStringList.Create;
  try
    P.Executable := 'avahi-browse';
    P.Parameters.Add('-t');
    P.Parameters.Add('-r');
    P.Parameters.Add('-p');
    P.Parameters.Add('_elg._tcp');
    // Do NOT use poWaitOnExit - it deadlocks if pipe buffer fills
    P.Options := [poUsePipes, poStderrToOutPut];
    try
      P.Execute;
      // Read output incrementally until process exits
      while P.Running do
      begin
        if (CancelFlag <> nil) and CancelFlag^ then
        begin
          P.Terminate(0);
          Break;
        end;
        BytesRead := P.Output.Read(TmpBuf, SizeOf(TmpBuf));
        if BytesRead > 0 then
          Buf.Write(TmpBuf, BytesRead)
        else
          Sleep(50);
      end;
      // Read any remaining data after process exits
      repeat
        BytesRead := P.Output.Read(TmpBuf, SizeOf(TmpBuf));
        if BytesRead > 0 then
          Buf.Write(TmpBuf, BytesRead);
      until BytesRead = 0;

      // Parse the collected output
      Buf.Position := 0;
      Out_.LoadFromStream(Buf);

      for I := 0 to Out_.Count - 1 do
      begin
        if (CancelFlag <> nil) and CancelFlag^ then Break;

        Line := Out_[I];
        if (Length(Line) = 0) or (Line[1] <> '=') then Continue;
        Fields.Clear;
        Fields.Delimiter := ';';
        Fields.StrictDelimiter := True;
        Fields.DelimitedText := Line;
        if Fields.Count < 9 then Continue;
        Addr := Fields[7];
        LName := Fields[3];
        // Decode avahi decimal escapes: \032 = chr(32) = space, etc.
        while Pos('\', LName) > 0 do
        begin
          J := Pos('\', LName);
          if (J + 3 <= Length(LName)) and
             (LName[J+1] in ['0'..'9']) and
             (LName[J+2] in ['0'..'9']) and
             (LName[J+3] in ['0'..'9']) then
          begin
            LName := Copy(LName, 1, J-1) +
              Chr(StrToIntDef(Copy(LName, J+1, 3), 32)) +
              Copy(LName, J+4, Length(LName));
          end
          else
            Break;
        end;
        LPort := StrToIntDef(Fields[8], 9123);
        // IPv4 only
        if (Pos(':', Addr) > 0) or (Pos('.', Addr) = 0) then Continue;
        // Dedup
        Dup := False;
        for J := 0 to Cnt - 1 do
          if Result[J].Address = Addr then begin Dup := True; Break; end;
        if Dup then Continue;
        SetLength(Result, Cnt + 1);
        Result[Cnt].Address := Addr;
        Result[Cnt].Port := LPort;
        Result[Cnt].DisplayName := LName;
        Inc(Cnt);
      end;
    except
      // avahi not available
    end;
  finally
    Fields.Free;
    P.Free;
    Buf.Free;
    Out_.Free;
  end;
end;

{ Parses an IPv4 dotted-quad string into a 32-bit integer.
  Returns 0 on failure. }
function IPToUInt32(const S: string): UInt32;
var
  Parts: array[0..3] of integer;
  P, Start, Idx: integer;
  Tok: string;
begin
  Result := 0;
  Idx := 0;
  Start := 1;
  for P := 1 to Length(S) + 1 do
  begin
    if (P > Length(S)) or (S[P] = '.') then
    begin
      if Idx > 3 then Exit;
      Tok := Copy(S, Start, P - Start);
      Parts[Idx] := StrToIntDef(Tok, -1);
      if (Parts[Idx] < 0) or (Parts[Idx] > 255) then Exit;
      Inc(Idx);
      Start := P + 1;
    end;
  end;
  if Idx <> 4 then Exit;
  Result := (UInt32(Parts[0]) shl 24) or (UInt32(Parts[1]) shl 16) or
            (UInt32(Parts[2]) shl 8) or UInt32(Parts[3]);
end;

{ Converts a 32-bit integer back to dotted-quad string. }
function UInt32ToIP(V: UInt32): string;
begin
  Result := Format('%d.%d.%d.%d', [
    (V shr 24) and $FF,
    (V shr 16) and $FF,
    (V shr 8) and $FF,
    V and $FF]);
end;

type
  TSubnetInfo = record
    Valid: boolean;
    LocalIP: string;
    CIDR: integer;           // prefix length, e.g. 24
    NetworkAddr: UInt32;     // first address (network)
    BroadcastAddr: UInt32;   // last address (broadcast)
    LocalAddr: UInt32;       // our IP as uint32
    HostCount: UInt32;       // number of scannable host addresses
  end;

{ Runs a command and returns its stdout as a string. }
function RunCmd(const Exe: string; const Args: array of string): string;
var
  P: TProcess;
  Buf: TMemoryStream;
  TmpBuf: array[0..4095] of byte;
  BytesRead: integer;
begin
  Result := '';
  P := TProcess.Create(nil);
  Buf := TMemoryStream.Create;
  try
    P.Executable := Exe;
    for BytesRead := 0 to High(Args) do
      P.Parameters.Add(Args[BytesRead]);
    P.Options := [poUsePipes, poStderrToOutPut];
    try
      P.Execute;
      while P.Running do
      begin
        BytesRead := P.Output.Read(TmpBuf, SizeOf(TmpBuf));
        if BytesRead > 0 then
          Buf.Write(TmpBuf, BytesRead)
        else
          Sleep(20);
      end;
      repeat
        BytesRead := P.Output.Read(TmpBuf, SizeOf(TmpBuf));
        if BytesRead > 0 then
          Buf.Write(TmpBuf, BytesRead);
      until BytesRead = 0;
      Buf.Position := 0;
      SetLength(Result, Buf.Size);
      if Buf.Size > 0 then
        Buf.Read(Result[1], Buf.Size);
    except
    end;
  finally
    Buf.Free;
    P.Free;
  end;
end;

{ Parses local network info. Tries multiple methods:
  1) ip -4 -o addr show scope global
  2) ip route get 1.1.1.1 → find src IP → ip -4 -o addr show dev <iface>
  Falls back through each if earlier ones fail. }
function LM_GetSubnetInfo: TSubnetInfo;
var
  Raw: string;
  Lines: TStringList;
  I, SlashPos, SrcPos, DevPos: integer;
  Line, Token, IPStr, CIDRStr: string;
  Mask: UInt32;
  DevName: string;
  ParsedIP: string;
  ParsedCIDR: integer;
  ParsedAddr: UInt32;
  Found: boolean;

  function TryParseLine(const ALine: string): boolean;
  var
    Tk, IP2, CIDR2: string;
    Sp, Sl: integer;
  begin
    Result := False;
    if Pos('inet ', ALine) = 0 then Exit;
    Tk := Copy(ALine, Pos('inet ', ALine) + 5, Length(ALine));
    Sp := Pos(' ', Tk);
    if Sp > 0 then Tk := Copy(Tk, 1, Sp - 1);
    Sl := Pos('/', Tk);
    if Sl = 0 then Exit;
    IP2 := Copy(Tk, 1, Sl - 1);
    CIDR2 := Copy(Tk, Sl + 1, Length(Tk));
    ParsedIP := IP2;
    ParsedCIDR := StrToIntDef(CIDR2, 0);
    ParsedAddr := IPToUInt32(IP2);
    if (ParsedAddr <> 0) and (ParsedCIDR >= 8) and (ParsedCIDR <= 30) then
      Result := True;
  end;

begin
  Result.Valid := False;
  Result.LocalIP := '';
  Result.CIDR := 0;
  Result.HostCount := 0;
  ParsedIP := '';
  ParsedCIDR := 0;
  ParsedAddr := 0;
  Found := False;

  // ── Method 1: ip -4 -o addr show scope global ──
  // Skip virtual/Docker interfaces: docker0, br-*, veth*, virbr*, lo
  Raw := RunCmd('ip', ['-4', '-o', 'addr', 'show', 'scope', 'global']);
  if Raw <> '' then
  begin
    Lines := TStringList.Create;
    try
      Lines.Text := Raw;
      for I := 0 to Lines.Count - 1 do
      begin
        Line := Trim(Lines[I]);
        // Skip Docker/virtual interfaces by name
        if (Pos(' docker', Line) > 0) or
           (Pos(' br-', Line) > 0) or
           (Pos(' veth', Line) > 0) or
           (Pos(' virbr', Line) > 0) or
           (Pos(' lo ', Line) > 0) then
          Continue;
        if TryParseLine(Line) then
        begin
          Found := True;
          Break;
        end;
      end;
    finally
      Lines.Free;
    end;
  end;

  // ── Method 2: ip route get → find interface → query that interface ──
  if not Found then
  begin
    Raw := RunCmd('ip', ['route', 'get', '1.1.1.1']);
    // Output: "1.1.1.1 via 192.168.1.1 dev eth0 src 192.168.1.50 ..."
    DevName := '';
    DevPos := Pos(' dev ', Raw);
    if DevPos > 0 then
    begin
      Token := Copy(Raw, DevPos + 5, Length(Raw));
      SlashPos := Pos(' ', Token);
      if SlashPos > 0 then
        DevName := Copy(Token, 1, SlashPos - 1);
    end;
    // Extract src IP as fallback
    SrcPos := Pos(' src ', Raw);
    if SrcPos > 0 then
    begin
      Token := Copy(Raw, SrcPos + 5, Length(Raw));
      SlashPos := Pos(' ', Token);
      if SlashPos > 0 then
        Token := Trim(Copy(Token, 1, SlashPos - 1))
      else
        Token := Trim(Token);
      ParsedIP := Token;
      ParsedAddr := IPToUInt32(Token);
    end;
    // Now query that specific interface for the CIDR
    if DevName <> '' then
    begin
      Raw := RunCmd('ip', ['-4', '-o', 'addr', 'show', 'dev', DevName]);
      if Raw <> '' then
      begin
        Lines := TStringList.Create;
        try
          Lines.Text := Raw;
          for I := 0 to Lines.Count - 1 do
          begin
            Line := Trim(Lines[I]);
            if TryParseLine(Line) then
            begin
              Found := True;
              Break;
            end;
          end;
        finally
          Lines.Free;
        end;
      end;
    end;
  end;

  // ── Store parsed results into Result ──
  Result.LocalIP := ParsedIP;
  Result.CIDR := ParsedCIDR;
  Result.LocalAddr := ParsedAddr;

  // ── If we have IP but no CIDR, assume /24 ──
  if (Result.LocalAddr <> 0) and ((Result.CIDR < 8) or (Result.CIDR > 30)) then
    Result.CIDR := 24;

  // ── Compute network range ──
  if (Result.LocalAddr <> 0) and (Result.CIDR >= 8) and (Result.CIDR <= 30) then
  begin
    Mask := UInt32($FFFFFFFF) shl (32 - Result.CIDR);
    Result.NetworkAddr := Result.LocalAddr and Mask;
    Result.BroadcastAddr := Result.NetworkAddr or (not Mask);
    if Result.BroadcastAddr > Result.NetworkAddr + 1 then
      Result.HostCount := Result.BroadcastAddr - Result.NetworkAddr - 1
    else
      Result.HostCount := 0;
    Result.Valid := True;
  end;
end;

function LM_GetSubnetDescription: string;
var
  Sub: TSubnetInfo;
begin
  Sub := LM_GetSubnetInfo;
  if Sub.Valid then
    Result := Format('%s/%d (%s - %s, %d hosts)',
      [Sub.LocalIP, Sub.CIDR,
       UInt32ToIP(Sub.NetworkAddr + 1),
       UInt32ToIP(Sub.BroadcastAddr - 1),
       Sub.HostCount])
  else
    Result := 'Could not detect local subnet';
end;

function LM_GetLocalIP: string;
var
  Info: TSubnetInfo;
begin
  Info := LM_GetSubnetInfo;
  if Info.Valid then
    Result := Info.LocalIP
  else
    Result := '';
end;

{ Scans every host address in the local subnet for Elgato lights on port 9123.
  Uses the same LM_FetchState that the poll timer uses successfully. }
function LM_ScanSubnet(CancelFlag: PBoolean = nil): TFoundLightArray;
var
  Sub: TSubnetInfo;
  HostIP: UInt32;
  MaxHosts: UInt32;
  Addr: string;
  St: TLightState;
  Info: TLightInfo;
  J, Cnt: integer;
  Dup: boolean;
  Log: TStringList;
  LogPath: string;
  Tested, Found: integer;
const
  MAX_SCAN_HOSTS = 4094;
begin
  Result := nil;
  Cnt := 0;
  Tested := 0;
  Found := 0;
  LogPath := GetEnvironmentVariable('HOME') + '/.config/elgato-light-controller/scan.log';

  Log := TStringList.Create;
  try
    Sub := LM_GetSubnetInfo;
    Log.Add('Subnet: ' + Sub.LocalIP + '/' + IntToStr(Sub.CIDR));
    Log.Add('Valid: ' + BoolToStr(Sub.Valid, 'True', 'False'));
    Log.Add('Network: ' + UInt32ToIP(Sub.NetworkAddr));
    Log.Add('Broadcast: ' + UInt32ToIP(Sub.BroadcastAddr));
    Log.Add('HostCount: ' + IntToStr(Sub.HostCount));
    Log.Add('---');

    if not Sub.Valid then begin Log.SaveToFile(LogPath); Exit; end;
    if Sub.HostCount = 0 then begin Log.SaveToFile(LogPath); Exit; end;

    MaxHosts := Sub.HostCount;
    if MaxHosts > MAX_SCAN_HOSTS then
      MaxHosts := MAX_SCAN_HOSTS;

    HostIP := Sub.NetworkAddr + 1;
    while HostIP < Sub.BroadcastAddr do
    begin
      if (HostIP - Sub.NetworkAddr) > MaxHosts then Break;
      if (CancelFlag <> nil) and CancelFlag^ then
      begin
        Log.Add('CANCELLED at ' + UInt32ToIP(HostIP));
        Break;
      end;

      if HostIP = Sub.LocalAddr then
      begin
        Inc(HostIP);
        Continue;
      end;

      Addr := UInt32ToIP(HostIP);
      Inc(Tested);
      St := LM_FetchState(Addr, 9123);
      if St.Online then
      begin
        Inc(Found);
        Log.Add('FOUND: ' + Addr + ' on=' + BoolToStr(St.IsOn, '1', '0') +
                ' bright=' + IntToStr(St.Brightness) +
                ' temp=' + IntToStr(St.Temperature));

        Dup := False;
        for J := 0 to Cnt - 1 do
          if Result[J].Address = Addr then begin Dup := True; Break; end;
        if not Dup then
        begin
          SetLength(Result, Cnt + 1);
          Result[Cnt].Address := Addr;
          Result[Cnt].Port := 9123;
          Info := LM_FetchInfo(Addr, 9123);
          if Info.Online and (Info.ProductName <> '') then
            Result[Cnt].DisplayName := Info.ProductName
          else
            Result[Cnt].DisplayName := 'Elgato Light';
          Inc(Cnt);
        end;
      end;

      Inc(HostIP);
    end;

    Log.Add('---');
    Log.Add('Tested: ' + IntToStr(Tested));
    Log.Add('Found: ' + IntToStr(Found));
    Log.Add('Added: ' + IntToStr(Cnt));
    Log.SaveToFile(LogPath);
  finally
    Log.Free;
  end;
end;

function MiredsToKelvin(M: integer): integer;
begin
  if M <= 0 then M := 1;
  Result := Round(1000000 / M);
  Result := ((Result + 25) div 50) * 50;
end;

function KelvinToMireds(K: integer): integer;
begin
  if K <= 0 then K := 1;
  Result := Round(1000000 / K);
  if Result < 143 then Result := 143;
  if Result > 344 then Result := 344;
end;

end.
