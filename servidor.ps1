# Pagina local para bajar videos de links con yt-dlp. Gratis, todo queda en tu PC.
$ErrorActionPreference = 'Continue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$base = $PSScriptRoot
$bin = Join-Path $base 'herramientas'
$out = Join-Path $base 'videos'
$tmp = Join-Path $bin 'tmp'
New-Item -ItemType Directory -Force -Path $bin, $out, $tmp | Out-Null
$ytdlp = Join-Path $bin 'yt-dlp.exe'
$ffmpegExe = Join-Path $bin 'ffmpeg.exe'
$puerto = 8765

if (-not (Test-Path $ytdlp)) {
  Write-Host 'Primera vez: bajando yt-dlp (una sola vez)...'
  Invoke-WebRequest 'https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe' -OutFile $ytdlp
}
if (-not (Test-Path $ffmpegExe)) {
  Write-Host 'Primera vez: bajando ffmpeg (una sola vez, tarda unos minutos)...'
  $zip = Join-Path $bin 'ffmpeg.zip'
  Invoke-WebRequest 'https://github.com/yt-dlp/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest-win64-gpl.zip' -OutFile $zip
  $tdir = Join-Path $bin 'ff_tmp'
  Expand-Archive $zip -DestinationPath $tdir -Force
  Get-ChildItem $tdir -Recurse -Filter 'ffmpeg.exe' | Select-Object -First 1 | Copy-Item -Destination $ffmpegExe
  Remove-Item $zip, $tdir -Recurse -Force
}
& $ytdlp -U 2>&1 | Out-Null

# Baja la ultima version de la pantalla. Si no hay internet o falla, usa la que ya tenes.
try {
  $nueva = Join-Path $base 'index.nueva.html'
  Invoke-WebRequest 'https://raw.githubusercontent.com/juaniescalante00-commits/bajar-videos/main/index.html' -OutFile $nueva -UseBasicParsing -TimeoutSec 15
  if ((Get-Item $nueva).Length -gt 2000 -and (Select-String -Path $nueva -Pattern 'Bajar videos' -Quiet)) { Move-Item $nueva (Join-Path $base 'index.html') -Force }
} catch {}
Remove-Item (Join-Path $base 'index.nueva.html') -ErrorAction SilentlyContinue

$jobs = @{}

function LeerTexto($p) {
  try {
    $fs = [IO.File]::Open($p, 'Open', 'Read', 'ReadWrite')
    $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)
    $t = $sr.ReadToEnd(); $sr.Close(); return $t
  } catch { return '' }
}

function NuevoIntento($job) {
  $job.intento = $job.intento + 1
  $a = @('--no-playlist','-f','bv*+ba/b','--merge-output-format','mp4','--ffmpeg-location',$bin,'--newline','-o',$job.plantilla,'--print','after_move:filepath','--print','after_move:META|%(title).150s|%(uploader)s|%(duration)s')
  if ($job.intento -eq 2) { $a += @('--cookies-from-browser','chrome') }
  if ($job.intento -eq 3) { $a += @('--cookies-from-browser','edge') }
  $a += @('--', $job.url)
  $q = ($a | ForEach-Object { '"' + ($_ -replace '"','\"') + '"' }) -join ' '
  $job.proc = Start-Process -FilePath $ytdlp -ArgumentList $q -RedirectStandardOutput $job.log -RedirectStandardError $job.err -WindowStyle Hidden -PassThru
  $null = $job.proc.Handle
  $job.pct = 0
}

function Terminar($job) {
  $lineas = (LeerTexto $job.log) -split "`r?`n"
  $archivo = ''
  $titulo = ''; $autor = ''; $dur = ''
  foreach ($l in $lineas) {
    if ($l -like 'META|*') {
      $p = $l.Split('|')
      if ($p.Length -ge 4) { $titulo = ($p[1..($p.Length - 3)] -join '|'); $autor = $p[$p.Length - 2]; $dur = $p[$p.Length - 1] }
    } elseif ($l -and -not $l.StartsWith('[') -and (Test-Path -LiteralPath $l)) { $archivo = $l }
  }
  if (-not $archivo) { $job.estado = 'error'; $job.detalle = 'No encontre el archivo bajado.'; return }
  $hostn = ''
  try { $hostn = ([Uri]$job.url).Host } catch {}
  $meta = [ordered]@{ url = $job.url; sitio = $hostn; titulo = $titulo; autor = $autor; duracion = $dur; etiqueta = $job.etiqueta; nota = $job.nota; fecha = (Get-Date).ToString('yyyy-MM-dd HH:mm') }
  $mp = [IO.Path]::ChangeExtension($archivo, 'meta.json')
  (ConvertTo-Json -InputObject $meta) | Set-Content -LiteralPath $mp -Encoding UTF8
  $job.estado = 'listo'; $job.pct = 100
}

function Fallar($job) {
  $txt = LeerTexto $job.err
  $ls = @($txt -split "`r?`n" | Where-Object { $_ -match 'ERROR' })
  $d = 'Sin detalle.'
  if ($ls.Count -gt 0) { $d = $ls[$ls.Count - 1] }
  $job.estado = 'error'; $job.detalle = $d
  try { Add-Content -LiteralPath (Join-Path $base 'errores.log') -Value ((Get-Date).ToString('yyyy-MM-dd HH:mm') + ' | ' + $job.url + ' | ' + $d) -Encoding UTF8 } catch {}
}

function Avanzar($job) {
  if ($job.estado -ne 'bajando') { return }
  if (-not $job.proc.HasExited) {
    $t = LeerTexto $job.log
    $m = [regex]::Matches($t, '(\d{1,3}(?:\.\d+)?)%')
    if ($m.Count -gt 0) { $job.pct = [double]$m[$m.Count - 1].Groups[1].Value }
    return
  }
  if ($job.proc.ExitCode -eq 0) { Terminar $job; return }
  if ($job.intento -lt 3) { NuevoIntento $job; return }
  Fallar $job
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
function Cuerpo($ctx) {
  $sr = New-Object IO.StreamReader($ctx.Request.InputStream, [Text.Encoding]::UTF8)
  return $sr.ReadToEnd()
}

$http = New-Object System.Net.HttpListener
$http.Prefixes.Add("http://localhost:$puerto/")
$http.Start()
$dir = "http://localhost:$puerto/"
Write-Host ''
Write-Host "Listo: $dir"
Write-Host 'Deja esta ventana abierta mientras lo usas. Para cerrar todo, cerrala.'

# Abre como app (ventana sola, sin barra del navegador). Si no se puede, abre el navegador normal.
$abierto = $false
foreach ($exe in @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Google\Chrome\Application\chrome.exe", "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe")) {
  if (-not $abierto -and (Test-Path $exe)) {
    Start-Process $exe -ArgumentList @("--app=$dir", '--window-size=520,900')
    $abierto = $true
  }
}
if (-not $abierto) { Start-Process $dir }

while ($http.IsListening) {
  $ctx = $http.GetContext()
  try {
    $ruta = $ctx.Request.Url.AbsolutePath
    if ($ruta -eq '/') {
      Responder $ctx ([IO.File]::ReadAllBytes((Join-Path $base 'index.html'))) 'text/html; charset=utf-8'
    }
    elseif ($ruta -eq '/bajar' -and $ctx.Request.HttpMethod -eq 'POST') {
      $d = (Cuerpo $ctx) | ConvertFrom-Json
      $url = ([string]$d.url).Trim()
      if ($url -match '^https?://\S+$') {
        $id = [guid]::NewGuid().ToString('N').Substring(0, 8)
        $fecha = Get-Date -Format 'yyyy-MM-dd_HHmmss'
        $job = @{ id = $id; url = $url; etiqueta = [string]$d.etiqueta; nota = [string]$d.nota; estado = 'bajando'; pct = 0; intento = 0; detalle = ''
                  plantilla = (Join-Path $out ($fecha + '_%(extractor)s_%(id)s.%(ext)s')); log = (Join-Path $tmp ($id + '.log')); err = (Join-Path $tmp ($id + '.err')) }
        $jobs[$id] = $job
        NuevoIntento $job
        Json $ctx @{ ok = $true; id = $id }
      } else { Json $ctx @{ ok = $false; detalle = 'Link no valido' } }
    }
    elseif ($ruta -eq '/estado') {
      $job = $jobs[$ctx.Request.QueryString['id']]
      if ($job) { Avanzar $job; Json $ctx @{ estado = $job.estado; pct = [math]::Round($job.pct, 0); intento = $job.intento; detalle = $job.detalle } }
      else { Json $ctx @{ estado = 'error'; pct = 0; detalle = 'Pedido desconocido' } }
    }
    elseif ($ruta -eq '/lista') {
      $f = @(Get-ChildItem $out -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.mp4','.webm','.mkv','.mov' } | Sort-Object LastWriteTime -Descending | ForEach-Object {
        $mp = [IO.Path]::ChangeExtension($_.FullName, 'meta.json')
        $t = ''; $e = ''; $u = ''; $nt = ''; $au = ''
        if (Test-Path -LiteralPath $mp) {
          try { $m = (Get-Content -LiteralPath $mp -Raw -Encoding UTF8) | ConvertFrom-Json; $t = [string]$m.titulo; $e = [string]$m.etiqueta; $u = [string]$m.url; $nt = [string]$m.nota; $au = [string]$m.autor } catch {}
        }
        @{ nombre = $_.Name; fecha = $_.LastWriteTime.ToString('dd/MM HH:mm'); mb = [math]::Round($_.Length / 1MB, 1); titulo = $t; etiqueta = $e; url = $u; nota = $nt; autor = $au }
      })
      Json $ctx $f
    }
    elseif ($ruta -eq '/etiqueta' -and $ctx.Request.HttpMethod -eq 'POST') {
      $d = (Cuerpo $ctx) | ConvertFrom-Json
      $n = [IO.Path]::GetFileName([string]$d.nombre)
      $mp = [IO.Path]::ChangeExtension((Join-Path $out $n), 'meta.json')
      $m = [ordered]@{}
      if (Test-Path -LiteralPath $mp) {
        $o = (Get-Content -LiteralPath $mp -Raw -Encoding UTF8) | ConvertFrom-Json
        foreach ($p in $o.PSObject.Properties) { $m[$p.Name] = $p.Value }
      }
      $m['etiqueta'] = [string]$d.etiqueta
      (ConvertTo-Json -InputObject $m) | Set-Content -LiteralPath $mp -Encoding UTF8
      Json $ctx @{ ok = $true }
    }
    elseif ($ruta -eq '/quitar' -and $ctx.Request.HttpMethod -eq 'POST') {
      $d = (Cuerpo $ctx) | ConvertFrom-Json
      $n = [IO.Path]::GetFileName([string]$d.nombre)
      $v = Join-Path $out $n
      $mp = [IO.Path]::ChangeExtension($v, 'meta.json')
      if (Test-Path -LiteralPath $v) { Remove-Item -LiteralPath $v -Force }
      if (Test-Path -LiteralPath $mp) {
        if ($d.todo -eq $true) { Remove-Item -LiteralPath $mp -Force }
        else {
          $reg = Join-Path $out '_registro'
          New-Item -ItemType Directory -Force -Path $reg | Out-Null
          Move-Item -LiteralPath $mp -Destination $reg -Force
        }
      }
      Json $ctx @{ ok = $true }
    }
    elseif ($ruta.StartsWith('/v/')) {
      $n = [IO.Path]::GetFileName([Uri]::UnescapeDataString($ruta.Substring(3)))
      $p = Join-Path $out $n
      if (Test-Path -LiteralPath $p) {
        $fs = [IO.File]::Open($p, 'Open', 'Read', 'ReadWrite')
        $len = $fs.Length; $ini = [int64]0; $fin = $len - 1
        $rh = $ctx.Request.Headers['Range']
        if ($rh -match 'bytes=(\d+)-(\d*)') {
          $ini = [int64]$Matches[1]
          if ($Matches[2]) { $fin = [int64]$Matches[2] }
          if ($fin -ge $len) { $fin = $len - 1 }
          $ctx.Response.StatusCode = 206
          $ctx.Response.AddHeader('Content-Range', "bytes $ini-$fin/$len")
        }
        $ctx.Response.ContentType = 'video/mp4'
        $ctx.Response.AddHeader('Accept-Ranges', 'bytes')
        $cnt = $fin - $ini + 1
        $ctx.Response.ContentLength64 = $cnt
        $null = $fs.Seek($ini, 'Begin')
        $buf = New-Object byte[] 262144
        while ($cnt -gt 0) {
          $r = $fs.Read($buf, 0, [int][Math]::Min($buf.Length, $cnt))
          if ($r -le 0) { break }
          $ctx.Response.OutputStream.Write($buf, 0, $r)
          $cnt -= $r
        }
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
