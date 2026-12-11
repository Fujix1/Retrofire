unit DpiImages;

interface

uses
  System.Classes, System.Generics.Collections, System.Types,
  Vcl.Controls, Vcl.Graphics, Vcl.ImgList;

const
  DesignPPI = 96;

type
  TDpiImages = class(TComponent)
  private
    FLists: TObjectDictionary<TImageList, TImageList>;
    FGlyphs: TObjectDictionary<Vcl.Graphics.TBitmap, Vcl.Graphics.TBitmap>;
    FPPI: Integer;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    function AddList(Images: TImageList): TImageList;
    procedure AddGlyph(Glyph: Vcl.Graphics.TBitmap);
    procedure SetGlyphSource(Glyph, Source: Vcl.Graphics.TBitmap);
    procedure ScaleForPPI(APPI: Integer);
  end;

procedure DrawNearest(Canvas: TCanvas; const Dest: TRect; Source: Vcl.Graphics.TBitmap);
procedure ScaleGlyph(Glyph, Source: Vcl.Graphics.TBitmap; PPI: Integer);

implementation

uses
  System.SysUtils, Winapi.Windows, Winapi.CommCtrl;

procedure StretchNearest(DestDC: HDC; const Dest: TRect;
  SourceDC: HDC; const Source: TRect);
var
  OldMode: Integer;
begin
  OldMode := SetStretchBltMode(DestDC, COLORONCOLOR);
  try
    if not StretchBlt(DestDC, Dest.Left, Dest.Top, Dest.Width, Dest.Height,
      SourceDC, Source.Left, Source.Top, Source.Width, Source.Height, SRCCOPY) then
      RaiseLastOSError;
  finally
    SetStretchBltMode(DestDC, OldMode);
  end;
end;

procedure DrawNearest(Canvas: TCanvas; const Dest: TRect; Source: Vcl.Graphics.TBitmap);
begin
  StretchNearest(Canvas.Handle, Dest, Source.Canvas.Handle,
    Rect(0, 0, Source.Width, Source.Height));
end;

procedure ScaleGlyph(Glyph, Source: Vcl.Graphics.TBitmap; PPI: Integer);
var
  Scaled: Vcl.Graphics.TBitmap;
begin
  if (PPI = DesignPPI) or Source.Empty then
  begin
    Glyph.Assign(Source);
    Exit;
  end;

  Scaled := Vcl.Graphics.TBitmap.Create;
  try
    Scaled.PixelFormat := pf24bit;
    Scaled.SetSize(MulDiv(Source.Width, PPI, DesignPPI),
      MulDiv(Source.Height, PPI, DesignPPI));
    DrawNearest(Scaled.Canvas, Rect(0, 0, Scaled.Width, Scaled.Height), Source);
    Scaled.TransparentColor := Source.TransparentColor;
    Glyph.Assign(Scaled);
  finally
    Scaled.Free;
  end;
end;

procedure CopyImagePlane(SourceDC: HDC; Plane: HBITMAP;
  const Source: TRect; Dest: Vcl.Graphics.TBitmap);
var
  Previous: HGDIOBJ;
begin
  Previous := SelectObject(SourceDC, Plane);
  if Previous = 0 then
    RaiseLastOSError;
  try
    StretchNearest(Dest.Canvas.Handle, Rect(0, 0, Dest.Width, Dest.Height),
      SourceDC, Source);
  finally
    SelectObject(SourceDC, Previous);
  end;
end;

procedure CopyScaledIcon(Source: HIMAGELIST; Index: Integer;
  SourceDC: HDC; const Bounds: TRect; Image, Mask: Vcl.Graphics.TBitmap);
var
  Icon: HICON;
  Info: TIconInfo;
begin
  Icon := ImageList_GetIcon(Source, Index, ILD_TRANSPARENT);
  if Icon = 0 then
    RaiseLastOSError;
  try
    if not GetIconInfo(Icon, Info) then
      RaiseLastOSError;
    try
      CopyImagePlane(SourceDC, Info.hbmColor, Bounds, Image);
      CopyImagePlane(SourceDC, Info.hbmMask, Bounds, Mask);
    finally
      DeleteObject(Info.hbmColor);
      DeleteObject(Info.hbmMask);
    end;
  finally
    DestroyIcon(Icon);
  end;
end;

procedure ScaleImageList(Images, Source: TCustomImageList; PPI: Integer);
var
  NewHandle: HIMAGELIST;
  SourceDC: HDC;
  Image, Mask: Vcl.Graphics.TBitmap;
  Bounds: TRect;
  I, Width, Height: Integer;
begin
  Width := MulDiv(Source.Width, PPI, DesignPPI);
  Height := MulDiv(Source.Height, PPI, DesignPPI);
  if PPI = DesignPPI then
    NewHandle := ImageList_Duplicate(Source.Handle)
  else
    NewHandle := ImageList_Create(Width, Height, ILC_COLOR32 or ILC_MASK,
      Source.Count, 4);
  if NewHandle = 0 then
    RaiseLastOSError;
  try
    if PPI <> DesignPPI then
    begin
      Image := Vcl.Graphics.TBitmap.Create;
      Mask := Vcl.Graphics.TBitmap.Create;
      SourceDC := CreateCompatibleDC(0);
      try
        if SourceDC = 0 then
          RaiseLastOSError;
        Image.PixelFormat := pf32bit;
        Image.SetSize(Width, Height);
        Mask.Monochrome := True;
        Mask.SetSize(Width, Height);
        Bounds := Rect(0, 0, Source.Width, Source.Height);
        for I := 0 to Source.Count - 1 do
        begin
          CopyScaledIcon(Source.Handle, I, SourceDC, Bounds, Image, Mask);
          if ImageList_Add(NewHandle, Image.Handle, Mask.Handle) = -1 then
            RaiseLastOSError;
        end;
      finally
        DeleteDC(SourceDC);
        Mask.Free;
        Image.Free;
      end;
    end;
    ImageList_SetBkColor(NewHandle, ImageList_GetBkColor(Images.Handle));
    Images.Handle := NewHandle;
    NewHandle := 0;
  finally
    if NewHandle <> 0 then
      ImageList_Destroy(NewHandle);
  end;
end;

constructor TDpiImages.Create(AOwner: TComponent);
begin
  inherited;
  FLists := TObjectDictionary<TImageList, TImageList>.Create([doOwnsValues]);
  FGlyphs := TObjectDictionary<Vcl.Graphics.TBitmap, Vcl.Graphics.TBitmap>.Create([doOwnsValues]);
  FPPI := DesignPPI;
end;

destructor TDpiImages.Destroy;
begin
  FGlyphs.Free;
  FLists.Free;
  inherited;
end;

function TDpiImages.AddList(Images: TImageList): TImageList;
begin
  Result := TImageList.Create(nil);
  FLists.Add(Images, Result);
  Result.Handle := ImageList_Duplicate(Images.Handle);
  if not Result.HandleAllocated then
    RaiseLastOSError;
  // Prevent native controls from scaling the images a second time.
  Images.Scaled := True;
end;

procedure TDpiImages.AddGlyph(Glyph: Vcl.Graphics.TBitmap);
var
  Source: Vcl.Graphics.TBitmap;
begin
  Source := Vcl.Graphics.TBitmap.Create;
  FGlyphs.Add(Glyph, Source);
  Source.Assign(Glyph);
end;

procedure TDpiImages.SetGlyphSource(Glyph, Source: Vcl.Graphics.TBitmap);
begin
  FGlyphs[Glyph].Assign(Source);
  ScaleGlyph(Glyph, Source, FPPI);
end;

procedure TDpiImages.ScaleForPPI(APPI: Integer);
var
  Images: TPair<TImageList, TImageList>;
  Glyph: TPair<Vcl.Graphics.TBitmap, Vcl.Graphics.TBitmap>;
begin
  if APPI = FPPI then
    Exit;
  for Images in FLists do
    ScaleImageList(Images.Key, Images.Value, APPI);
  for Glyph in FGlyphs do
    ScaleGlyph(Glyph.Key, Glyph.Value, APPI);
  FPPI := APPI;
end;

end.
