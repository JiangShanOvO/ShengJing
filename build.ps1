param(
  [string]$BuildName = '0.2.3',
  [int]$BuildNumber = 27
)
$ErrorActionPreference = 'Stop'
$flutter = 'D:\flutter\bin\flutter.bat'
$buildDir = 'D:\shenjing_app'
$apk = 'D:\录音\build\app\outputs\flutter-apk\app-release.apk'
Set-Location $buildDir
& $flutter build apk --release --build-name $BuildName --build-number $BuildNumber
Write-Host "APK: $apk"