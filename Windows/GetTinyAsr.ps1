# Builds TinyASR (Apache 2.0) from a fixed commit into the Tiny folder, with the three small files that come with the app:
# the one that finds speech, the language detector and the paragraph model. FlowVoice.csproj runs it once.
# Needs Git and Rust (https://rustup.rs). Languages are downloaded by the app itself, see Speech/Languages.cs.
$ErrorActionPreference='Stop'
$commit='82df8aaa266baacd80f54f80459028dd24e55b31' # the same as scripts/get-tinyasr.sh and Android/get-tinyasr.sh
$rust='1.100.1'
$out=Join-Path $PSScriptRoot 'Tiny'
$added=Join-Path $out 'paragraphs.rs'
# Get-FileHash is missing when this runs from PowerShell 7.
function Hash([string]$path){$file=[IO.File]::OpenRead($path);try{[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($file)).Replace('-','').ToLowerInvariant()}finally{$file.Dispose()}}
$mark="$commit $rust $(Hash $added)"
$done=Join-Path $out 'built.txt'
$files=@{
  'silero_vad.onnx'='f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31'
  'tinylid.bin'='fd4535843d26625a3267b5ca269e145007c62188da718672930bb409653e64bc'
  'tinypar.tpar'='0a1d94dd4580a67ba3a38946ff66681e2640bf02e411604410a12b6103896ac9'
}
if((Test-Path $done) -and (Get-Content $done -Raw).Trim() -eq $mark -and (Test-Path "$out\tinyasr.dll") -and !($files.Keys | Where-Object {!(Test-Path "$out\$_")})){exit 0}
foreach($tool in 'git','rustup'){if(!(Get-Command $tool -ErrorAction SilentlyContinue)){throw "$tool is needed to build TinyASR. Git is at https://git-scm.com and Rust at https://rustup.rs."}}
function Run([string]$program,[string[]]$rest){& $program @rest;if($LASTEXITCODE -ne 0){throw "$program $($rest -join ' ') failed"}}

$source=Join-Path ([IO.Path]::GetTempPath()) "flowvoice-tinyasr-$commit"
if(!(Test-Path "$source\Cargo.toml")){
  # The repository also holds 1.3 GB of speech models, which the app downloads one by one.
  if(!(Test-Path "$source\.git")){Run git @('-c','core.autocrlf=false','clone','--quiet','--no-checkout','--filter=blob:none','https://github.com/dkaraush/tinyasr',$source)}
  Run git @('-C',$source,'config','core.autocrlf','false')
  Run git (@('-C',$source,'sparse-checkout','set','--no-cone','/Cargo.toml','/src/','/LICENSE')+($files.Keys | ForEach-Object {"/models/$_.gz"}))
  Run git @('-C',$source,'checkout','--quiet',$commit)
}
if((& git -C $source rev-parse HEAD) -ne $commit){throw 'TinyASR is at another commit'}
Run git @('-C',$source,'checkout','--quiet','--','src/lib.rs')
Copy-Item $added "$source\src\flowvoice.rs" -Force
[IO.File]::AppendAllText("$source\src\lib.rs","`n#[cfg(feature = `"c-api`")]`nmod flowvoice; // added by FlowVoice`n")

Run rustup @('toolchain','install',$rust,'--profile','minimal','--target','x86_64-pc-windows-msvc','--no-self-update')
# The C runtime goes into the library, so nothing else has to be on the PC.
$env:RUSTFLAGS='-C target-feature=+crt-static'
Run cargo @("+$rust",'rustc','--quiet','--release','--features','c-api','--crate-type','cdylib','--manifest-path',"$source\Cargo.toml",'--target','x86_64-pc-windows-msvc')
Copy-Item "$source\target\x86_64-pc-windows-msvc\release\tinyasr.dll" $out -Force
Copy-Item "$source\LICENSE" "$out\TinyASR.LICENSE.txt" -Force
foreach($name in $files.Keys){
  $from=[IO.File]::OpenRead("$source\models\$name.gz");$to=[IO.File]::Create("$out\$name")
  try{$unpack=New-Object IO.Compression.GZipStream($from,[IO.Compression.CompressionMode]::Decompress);$unpack.CopyTo($to);$unpack.Dispose()}finally{$to.Dispose();$from.Dispose()}
  if((Hash "$out\$name") -ne $files[$name]){Remove-Item "$out\$name";throw "$name is not the expected file"}
}
Set-Content $done $mark
Write-Host "TinyASR built: $((Get-Item "$out\tinyasr.dll").Length) bytes"
