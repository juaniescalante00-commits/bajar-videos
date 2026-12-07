# Pagina local para bajar videos de links con yt-dlp. Gratis, todo queda en tu PC.
$ErrorActionPreference = 'Continue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$base = $PSScriptRoot
$bin = Join-Path $base 'herramientas'
$out = Join-Path $base 'videos'
New-Item -ItemType Directory -Force -Path $bin, $out | Out-Null
$ytdlp = Join-Path $bin 'yt-dlp.exe'
$ffmpegExe = Join-Path $bin 'ffmpeg.exe'

if (-not (Test-Path $ytdlp)) {
  Write-Host 'Primera vez: bajando yt-dlp (una sola vez)...'
  Invoke-WebRequest 'https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe' -OutFile $ytdlp
}
if (-not (Test-Path $ffmpegExe)) {
  Write-Host 'Primera vez: bajando ffmpeg (una sola vez, tarda unos minutos)...'
  $zip = Join-Path $bin 'ffmpeg.zip'
  Invoke-WebRequest 'https://github.com/yt-dlp/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest-win64-gpl.zip' -OutFile $zip
  $tmp = Join-Path $bin 'ff_tmp'
  Expand-Archive $zip -DestinationPath $tmp -Force
  Get-ChildItem $tmp -Recurse -Filter 'ffmpeg.exe' | Select-Object -First 1 | Copy-Item -Destination $ffmpegExe
  Remove-Item $zip, $tmp -Recurse -Force
}
& $ytdlp -U 2>&1 | Out-Null
# Baja la ultima version de la pantalla. Si no hay internet o falla, usa la que ya tenes.
try { Invoke-WebRequest 'https://raw.githubusercontent.com/juaniescalante00-commits/bajar-videos/main/index.html' -OutFile (Join-Path $base 'index.nueva.html') -UseBasicParsing -TimeoutSec 15; if ((Get-Item (Join-Path $base 'index.nueva.html')).Length -gt 2000 -and (Select-String -Path (Join-Path $base 'index.nueva.html') -Pattern 'Bajar videos' -Quiet)) { Move-Item (Join-Path $base 'index.nueva.html') (Join-Path $base 'index.html') -Force } } catch {}
Remove-Item (Join-Path $base 'index.nueva.html') -ErrorAction SilentlyContinue

function Bajar($url) {
  $fecha = Get-Date -Format 'yyyy-MM-dd_HHmm'
  $plantilla = Join-Path $out ($fecha + '_%(extractor)s_%(id)s.%(ext)s')
  $a = @('--no-playlist','-f','bv*+ba/b','--merge-output-format','mp4','--ffmpeg-location',$bin,'-o',$plantilla,'--print','after_move:filepath')
  $r = & $ytdlp @a '--' $url 2>&1
  if ($LASTEXITCODE -ne 0) { $r = & $ytdlp @a '--cookies-from-browser' 'chrome' '--' $url 2>&1 }
  if ($LASTEXITCODE -ne 0) { $r = & $ytdlp @a '--cookies-from-browser' 'edge' '--' $url 2>&1 }
  if ($LASTEXITCODE -eq 0) { return @{ ok = $true; mensaje = '' } }
  $msg = ($r | Select-Object -Last 3) -join ' '
  return @{ ok = $false; mensaje = $msg }
}

function Responder($ctx, $bytes, $tipo) {
  $ctx.Response.ContentType = $tipo
  $ctx.Response.ContentLength64 = $bytes.Length
  $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
  $ctx.Response.OutputStream.Close()
}
function Json($ctx, $obj) {
  $txt = ConvertTo-Json -InputObject $obj -Depth 5 -Compress
  Responder $ctx ([Text.Encoding]::UTF8.GetBytes($txt)) 'application/json; charset=utf-8'
}

$puerto = 8765
$http = New-Object System.Net.HttpListener
$http.Prefixes.Add("http://localhost:$puerto/")
$http.Start()
Write-Host ''
Write-Host "Listo. Se abre en el navegador: http://localhost:$puerto/"
Write-Host 'Deja esta ventana abierta mientras lo usas. Para cerrar, cerrala.'
Start-Process "http://localhost:$puerto/"

while ($http.IsListening) {
  $ctx = $http.GetContext()
  try {
    $ruta = $ctx.Request.Url.AbsolutePath
    if ($ruta -eq '/') {
      $html = [IO.File]::ReadAllBytes((Join-Path $base 'index.html'))
      Responder $ctx $html 'text/html; charset=utf-8'
    }
    elseif ($ruta -eq '/bajar' -and $ctx.Request.HttpMethod -eq 'POST') {
      $sr = New-Object IO.StreamReader($ctx.Request.InputStream, [Text.Encoding]::UTF8)
      $url = $sr.ReadToEnd().Trim()
      if ($url -match '^https?://\S+$') { Json $ctx (Bajar $url) }
      else { Json $ctx @{ ok = $false; mensaje = 'Link no valido' } }
    }
    elseif ($ruta -eq '/lista') {
      $f = @(Get-ChildItem $out -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.mp4','.webm','.mkv','.mov' } | Sort-Object LastWriteTime -Descending | ForEach-Object {
        @{ nombre = $_.Name; fecha = $_.LastWriteTime.ToString('dd/MM HH:mm'); mb = [math]::Round($_.Length / 1MB, 1) }
      })
      Json $ctx $f
    }
    elseif ($ruta.StartsWith('/v/')) {
      $n = [IO.Path]::GetFileName([Uri]::UnescapeDataString($ruta.Substring(3)))
      $p = Join-Path $out $n
      if (Test-Path $p) {
        $ctx.Response.ContentType = 'video/mp4'
        $fs = [IO.File]::OpenRead($p)
        $ctx.Response.ContentLength64 = $fs.Length
        $fs.CopyTo($ctx.Response.OutputStream)
        $fs.Close()
        $ctx.Response.OutputStream.Close()
      } else { $ctx.Response.StatusCode = 404; $ctx.Response.Close() }
    }
    elseif ($ruta -eq '/abrir') {
      Start-Process explorer.exe $out
      Json $ctx @{ ok = $true }
    }
    else { $ctx.Response.StatusCode = 404; $ctx.Response.Close() }
  } catch {
    try { $ctx.Response.Abort() } catch {}
  }
}
