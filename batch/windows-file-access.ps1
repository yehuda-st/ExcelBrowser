param([Parameter(Mandatory=$true)][string]$Path)
$ErrorActionPreference = 'Stop'
[Console]::InputEncoding = [Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class AppendNative {
 [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
 public static extern IntPtr CreateFileW(string path,uint access,uint share,IntPtr sec,uint creation,uint flags,IntPtr template);
 [DllImport("kernel32.dll",SetLastError=true)]
 public static extern bool WriteFile(IntPtr h,byte[] data,uint count,out uint written,IntPtr overlapped);
 [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);
}
'@
$lock = [IO.File]::Open($Path+'.lock',[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::Write,[IO.FileShare]::None)
try {
 $bytes=[IO.File]::ReadAllBytes($Path)
 [Console]::WriteLine([Convert]::ToBase64String($bytes))
 $line=[Console]::ReadLine()
 if ($null -eq $line -or $line -eq '') { exit 0 }
 $data=[Convert]::FromBase64String($line)
 $h=[AppendNative]::CreateFileW($Path,4,1,[IntPtr]::Zero,3,128,[IntPtr]::Zero)
 if ($h.ToInt64() -eq -1) { throw 'Append open failed' }
 try {
  [uint32]$written=0
  if (-not [AppendNative]::WriteFile($h,$data,$data.Length,[ref]$written,[IntPtr]::Zero) -or $written -ne $data.Length) { throw 'Append write failed or partial write' }
 } finally { [void][AppendNative]::CloseHandle($h) }
} finally { $lock.Dispose() }
