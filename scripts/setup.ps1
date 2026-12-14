<#
.SYNOPSIS
  Creates the campus_food database and writes web/config.php (Windows).

.DESCRIPTION
  1. Finds mysql.exe (PATH, MySQL Installer folder or Laragon).
  2. Runs campus_food.sql as root. WARNING: this drops and recreates the
     campus_food database, so any orders you made are lost.
  3. Gives the web account (app_web) a new random password.
  4. Writes web/config.php with that password (an old one is kept as config.php.bak).

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\setup.ps1
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\setup.ps1 -NoRootPassword      # Laragon / root without a password
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\setup.ps1 -Port 3307
#>
param(
    [int]$Port = 3306,
    [string]$User = 'root',
    [switch]$NoRootPassword,
    [string]$MysqlPath
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

function Find-Mysql {
    if ($MysqlPath) { return $MysqlPath }
    $cmd = Get-Command mysql -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $candidates = @(
        "$env:ProgramFiles\MySQL\MySQL Server 8*\bin\mysql.exe",
        "$env:ProgramFiles\MySQL\MySQL Server 9*\bin\mysql.exe",
        'C:\laragon\bin\mysql\mysql-8*\bin\mysql.exe',
        'C:\laragon\bin\mysql\mysql-9*\bin\mysql.exe'
    )
    foreach ($pattern in $candidates) {
        $hit = Get-ChildItem $pattern -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | Select-Object -First 1
        if ($hit) { return $hit.FullName }
    }
    return $null
}

$mysql = Find-Mysql
if (-not $mysql) {
    Write-Host 'Could not find mysql.exe.' -ForegroundColor Red
    Write-Host 'Install MySQL 8 (see README), or pass its path:  -MysqlPath "C:\path\to\mysql.exe"'
    exit 1
}
Write-Host "Using $mysql"

# A random password for app_web: letters and digits plus fixed symbols, so it
# also passes MySQL's validate_password policy if that plugin is on.
$chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789'
$bytes = New-Object byte[] 18
[System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
$pw = 'Cf#' + (-join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })) + '9a'

# campus_food.sql followed by the password change, fed to mysql as one file.
# (PowerShell has no "<" redirection, and piping text would damage UTF-8.)
$tmp = Join-Path $env:TEMP ("campus_food_setup_{0}.sql" -f [guid]::NewGuid())
try {
    $sql = [IO.File]::ReadAllBytes((Join-Path $root 'campus_food.sql'))
    $tail = [Text.Encoding]::UTF8.GetBytes("`nALTER USER 'app_web'@'localhost' IDENTIFIED BY '$pw';`n")
    [IO.File]::WriteAllBytes($tmp, [byte[]]($sql + $tail))

    $mysqlArgs = @('-h', '127.0.0.1', '-P', "$Port", '-u', $User, '--default-character-set=utf8mb4')
    if (-not $NoRootPassword) {
        $mysqlArgs += '-p'
        Write-Host "Enter the MySQL password for '$User' when asked." -ForegroundColor Cyan
    }
    Write-Host 'Creating the campus_food database (about 10 seconds)...'
    $p = Start-Process -FilePath $mysql -ArgumentList $mysqlArgs -RedirectStandardInput $tmp -NoNewWindow -Wait -PassThru
    if ($p.ExitCode -ne 0) {
        Write-Host 'MySQL reported an error (see above). Nothing was changed in web/config.php.' -ForegroundColor Red
        exit $p.ExitCode
    }
} finally {
    Remove-Item $tmp -ErrorAction SilentlyContinue
}

# web/config.php from the sample, with this port and the new password.
$config = Join-Path $root 'web\config.php'
if (Test-Path $config) { Copy-Item $config "$config.bak" -Force }
$text = [IO.File]::ReadAllText((Join-Path $root 'web\config.sample.php'))
$text = $text -replace "'port'\s*=>\s*\d+", "'port'     => $Port"
$text = $text.Replace("'password' => 'CHANGE_ME'", "'password' => '$pw'")
[IO.File]::WriteAllText($config, $text, (New-Object Text.UTF8Encoding $false))

Write-Host ''
Write-Host 'Done. The database is ready and web\config.php is written.' -ForegroundColor Green
Write-Host 'Start the site with:  powershell -ExecutionPolicy Bypass -File scripts\start.ps1'
