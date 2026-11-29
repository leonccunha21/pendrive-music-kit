#Requires -Version 5.1
<#
  ConverterUSBExtreme.ps1 - converte ISOs >4GB em formato USBExtreme (ul.*) para OPL em FAT32.

  Formato seguindo o codigo do Open PS2 Loader (supportbase.c / system.c):
   - ul.cfg: sequencia de registros de 64 bytes (little-endian):
       name[32] | magic[3]="ul." | startup[12] | parts(u8) | media(u8) | unknown[4]=0 | Byte08=0x08 | unknown2[10]=0
   - partes: ul.<CRC32(name) %08X>.<startup>.<NN>  (hex 2 minusculo), na RAIZ; NN=00,01,...
   - CRC32: USBA_crc32 (poly 0x04C11DB7, big-endian, init 0, sem inversao final; max 32 chars).
   - 'startup': ID do jogo lido de SYSTEM.CNF (BOOT2/BOOT), ex. SLUS_123.45.
   - 'media': SCECdPS2DVD=0x14 (jogos >4GB sao DVD); SCECdPS2CD=0x12.
   - partes contiguas; total = tamanho da ISO; cada parte < 4GB; so ISO (.iso), NAO .zso.

  EXPERIMENTAL: nao foi validado num PS2/OPL real. Teste com UM jogo antes de gravar tudo.

  Uso:
    .\PS2\ConverterUSBExtreme.ps1 -InputDir <pasta com ISOs> -OutputDir <pasta de saida>
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$InputDir,
    [Parameter(Mandatory=$true)][string]$OutputDir
)

$ErrorActionPreference = 'Stop'

# --- CRC32 exato do OPL (USBA_crc32), em C# para semantica de int32/uint32 ---
if (-not ('PS2KitUSB' -as [type])) {
    Add-Type -TypeDefinition @'
public static class PS2KitUSB {
    static uint[] BuildTable() {
        uint[] crctab = new uint[256];
        for (int table = 0; table < 256; table++) {
            int crc = table << 24;
            for (int count = 8; count > 0; count--) {
                if (crc < 0) crc = crc << 1;
                else crc = (crc << 1) ^ 0x04C11DB7;
            }
            crctab[255 - table] = (uint)crc;
        }
        return crctab;
    }
    public static uint USBA_crc32(string s) {
        uint[] crctab = BuildTable();
        int len = s.Length;
        int count = 0;
        int crc = 0;
        int b;
        unchecked {
            do {
                b = (count < len) ? (int)(byte)s[count] : 0;
                count++;
                int idx = (b ^ ((crc >> 24) & 0xFF)) & 0xFF;
                crc = (int)(crctab[idx] ^ (((uint)(crc << 8)) & 0xFFFFFF00u));
            } while (b != 0 && count <= 32);
        }
        return (uint)crc;
    }
}
'@
}

# ---------------- ISO9660: ler SYSTEM.CNF -> startup ----------------
function Read-UInt32LE([byte[]]$b, [int]$off) {
    $r = ([uint32]$b[$off]) -bor ([uint32]$b[$off+1] -shl 8) -bor ([uint32]$b[$off+2] -shl 16) -bor ([uint32]$b[$off+3] -shl 24)
    return [uint32]$r
}

function Get-StartupFromISO([string]$isoPath) {
    $SECTOR = 2048
    $fs = New-Object IO.FileStream($isoPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read, 1MB, [IO.FileOptions]::SequentialScan)
    try {
        $imgLen = $fs.Length
        if ($imgLen -lt (18L * $SECTOR)) { return $null }
        # Primary Volume Descriptor @ sector 16 (so le os campos necessarios, nao o arquivo todo)
        $pvd = New-Object byte[] $SECTOR
        [void]$fs.Seek(16L * $SECTOR, [IO.SeekOrigin]::Begin)
        [void]$fs.Read($pvd, 0, $SECTOR)
        if ($pvd[0] -ne 1 -or [Text.Encoding]::ASCII.GetString($pvd, 1, 5) -ne 'CD001') { return $null }
        $rootRecLen = [int]$pvd[156]
        if ($rootRecLen -lt 34) { return $null }
        $rootExtent = Read-UInt32LE $pvd 158
        $rootDataLen = Read-UInt32LE $pvd 166
        $dirBase = [int64]$rootExtent * $SECTOR
        $dirLen = [int]([Math]::Min([int64]$rootDataLen, 16MB))
        $readDir = [int]([Math]::Min([int64]$dirLen, [Math]::Max(0L, $imgLen - $dirBase)))
        $dir = New-Object byte[] ([Math]::Max(1, $readDir))
        [void]$fs.Seek($dirBase, [IO.SeekOrigin]::Begin)
        $readDir = $fs.Read($dir, 0, $readDir)
        $cnfExtent = -1L; $cnfLen = 0L
        $i = 0
        while ($i -lt $readDir) {
            $recLen = [int]$dir[$i]
            if ($recLen -eq 0) { $i = ($i - ($i % $SECTOR) + $SECTOR); continue }
            if ($i + $recLen -gt $readDir) { break }
            $nameLen = [int]$dir[$i + 32]
            if ($nameLen -ge 1 -and ($i + 33 + $nameLen -le $readDir)) {
                $name = [Text.Encoding]::ASCII.GetString($dir, $i + 33, $nameLen)
                $base = $name
                $sc = $name.IndexOf(';')
                if ($sc -ge 0) { $base = $name.Substring(0, $sc) }
                if ($base -ieq 'SYSTEM.CNF' -or $name -ieq 'SYSTEM.CNF' -or $name -ieq 'SYSTEM.CNF;1') {
                    $cnfExtent = [int64](Read-UInt32LE $dir ($i + 2))
                    $cnfLen = [int64](Read-UInt32LE $dir ($i + 10))
                    break
                }
            }
            $i += $recLen
        }
        if ($cnfExtent -lt 0 -or $cnfLen -le 0 -or $cnfLen -gt 1MB) { return $null }
        $cnfBase = $cnfExtent * $SECTOR
        if (($cnfBase + $cnfLen) -gt $imgLen) { return $null }
        $cnf = New-Object byte[] ([int]$cnfLen)
        [void]$fs.Seek($cnfBase, [IO.SeekOrigin]::Begin)
        [void]$fs.Read($cnf, 0, $cnf.Length)
        $text = [Text.Encoding]::ASCII.GetString($cnf)
        $ok = $text -match '(?im)^\s*BOOT2\s*=\s*(?<v>[^;\r\n]+)'
        if (-not $ok) { $ok = $text -match '(?im)^\s*BOOT\s*=\s*(?<v>[^;\r\n]+)' }
        if (-not $ok) { return $null }
        $val = $Matches['v'].Trim()
        $bs = $val.LastIndexOf('\')
        if ($bs -ge 0) { $val = $val.Substring($bs + 1) }
        else { $colon = $val.IndexOf(':'); if ($colon -ge 0) { $val = $val.Substring($colon + 1).TrimStart('\') } }
        $val = $val.Trim().TrimStart('\').TrimEnd('\')
        if (-not $val) { return $null }
        return $val
    } finally { $fs.Dispose() }
}

function Get-AsciiPadded([string]$s, [int]$max, [int]$padLen) {
    $t = ([string]$s -replace '[^\x20-\x7E]', ' ')
    if ($t.Length -gt $max) { $t = $t.Substring(0, $max) }
    $t = $t.TrimEnd()
    $bytes = [Text.Encoding]::ASCII.GetBytes($t)
    $out = New-Object byte[] $padLen
    [Array]::Copy($bytes, 0, $out, 0, [Math]::Min($bytes.Length, $padLen))
    return $out
}

# ---------------- Conversao ----------------
$SECTOR = 2048
$PART_SIZE = 4294965248L   # 4GB - 2048, multiplo de 2048, < limite FAT32
$SCECdPS2DVD = 0x14
$FAT32_MAX_FILE = 4294967295L

if (-not (Test-Path -LiteralPath $InputDir -PathType Container)) { throw "Pasta de entrada nao encontrada: $InputDir" }
if (-not (Test-Path -LiteralPath $OutputDir)) { New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null }
$outDir = (Resolve-Path -LiteralPath $OutputDir).Path

$isos = @(Get-ChildItem -LiteralPath $InputDir -Recurse -File -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.Extension -ieq '.iso' -and $_.Length -gt $FAT32_MAX_FILE })

Write-Host ("ISOs >4GB para converter: {0}" -f $isos.Count)
$ulCfg = Join-Path $outDir 'ul.cfg'

$ulWriter = $null
try {
    $ulWriter = New-Object IO.FileStream($ulCfg, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None, 1MB)
    $buf = New-Object byte[] 8MB

    foreach ($iso in $isos) {
        $nome = [IO.Path]::GetFileNameWithoutExtension($iso.Name)
        $startup = Get-StartupFromISO $iso.FullName
        if (-not $startup) { Write-Warning ("{0}: SYSTEM.CNF/startup nao encontrado; pulando." -f $iso.Name); continue }
        $startup = ($startup -replace '[^A-Za-z0-9_.]', '').Trim()
        if (-not $startup) { Write-Warning ("{0}: startup invalido; pulando." -f $iso.Name); continue }
        $nomeSeguro = ($nome -replace '[^\x20-\x7E]', ' ').Trim()
        if ($nomeSeguro.Length -gt 32) { $nomeSeguro = $nomeSeguro.Substring(0, 32).TrimEnd() }
        $crc = [PS2KitUSB]::USBA_crc32($nomeSeguro)
        $crcHex = ('{0:X8}' -f $crc)
        $total = $iso.Length
        $parts = [int][Math]::Ceiling([double]$total / [double]$PART_SIZE)
        if ($parts -lt 1) { $parts = 1 }
        if ($parts -gt 255) { Write-Warning ("{0}: partes={1} > 255; pulando." -f $iso.Name, $parts); continue }

        Write-Host ("{0}  startup={1}  crc={2}  partes={3}" -f $iso.Name, $startup, $crcHex, $parts)

        $in = New-Object IO.FileStream($iso.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read, 1MB, [IO.FileOptions]::SequentialScan)
        try {
            for ($part = 0; $part -lt $parts; $part++) {
                $partName = "ul.{0}.{1}.{2:x2}" -f $crcHex, $startup, $part
                $partPath = Join-Path $outDir $partName
                $toWrite = $PART_SIZE
                $remaining = $total - ([int64]$part * $PART_SIZE)
                if ($remaining -lt $toWrite) { $toWrite = $remaining }
                $out = New-Object IO.FileStream($partPath, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None, 1MB)
                try {
                    $written = 0L
                    while ($written -lt $toWrite) {
                        $want = [int][Math]::Min([int64]$buf.Length, $toWrite - $written)
                        $n = $in.Read($buf, 0, $want)
                        if ($n -le 0) { break }
                        $out.Write($buf, 0, $n)
                        $written += $n
                    }
                } finally { $out.Dispose() }
            }
        } finally { $in.Dispose() }

        # Registro ul.cfg de 64 bytes
        $rec = New-Object byte[] 64
        $nameBytes = Get-AsciiPadded $nomeSeguro 32 32
        [Array]::Copy($nameBytes, 0, $rec, 0, 32)
        $rec[32] = [byte][char]'u'; $rec[33] = [byte][char]'l'; $rec[34] = [byte][char]'.'
        $startBytes = Get-AsciiPadded $startup 12 12
        [Array]::Copy($startBytes, 0, $rec, 35, 12)
        $rec[47] = [byte]$parts
        $rec[48] = [byte]$SCECdPS2DVD
        # 49-52 unknown=0 ; 53 Byte08=0x08 ; 54-63 unknown2=0
        $rec[53] = 0x08
        [void]$ulWriter.Write($rec, 0, 64)
        $ulWriter.Flush()
    }
} finally { if ($ulWriter) { $ulWriter.Dispose() } }

Write-Host ("Pronto. Saida em: {0}" -f $outDir)
Write-Host ("ul.cfg + ul.* na raiz. Com UsbExtreme=Sim o kit copia os ul.* na raiz do pendrive.")
