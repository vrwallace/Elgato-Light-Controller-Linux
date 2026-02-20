program elgato_light;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces,
  Forms,
  umain,
  ulightmanager,
  uconfig;

{$R *.res}

begin
  RequireDerivedFormResource := False;
  Application.Title := 'Elgato Light Controller';
  Application.Scaled := True;
  Application.Initialize;
  Application.CreateForm(TMainForm, MainForm);
  Application.Run;
end.
