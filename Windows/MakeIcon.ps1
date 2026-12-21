$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$src = [Drawing.Image]::FromFile((Resolve-Path "$PSScriptRoot/../FlowVoice/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png").Path)
$sizes = @(16,20,24,32,40,48,64,128,256)
$frames = @()
foreach ($size in $sizes) {
    $bitmap = [Drawing.Bitmap]::new($size,$size)
    $g = [Drawing.Graphics]::FromImage($bitmap)
    $g.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.PixelOffsetMode = [Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.DrawImage($src,0,0,$size,$size)
    $stream = [IO.MemoryStream]::new()
    $bitmap.Save($stream,[Drawing.Imaging.ImageFormat]::Png)
    $frames += ,$stream.ToArray()
    $stream.Dispose(); $g.Dispose(); $bitmap.Dispose()
}
$src.Dispose()
$out = [IO.BinaryWriter]::new([IO.File]::Create("$PSScriptRoot/FlowVoice.ico"))
try {
    $out.Write([uint16]0); $out.Write([uint16]1); $out.Write([uint16]$frames.Count)
    $offset = 6 + 16 * $frames.Count
    for ($i=0;$i -lt $frames.Count;$i++) {
        $edge = [byte]($sizes[$i] % 256)
        $out.Write($edge); $out.Write($edge); $out.Write([uint16]0)
        $out.Write([uint16]1); $out.Write([uint16]32)
        $out.Write([int]$frames[$i].Length); $out.Write([int]$offset)
        $offset += $frames[$i].Length
    }
    foreach ($frame in $frames) { $out.Write([byte[]]$frame) }
} finally { $out.Dispose() }
