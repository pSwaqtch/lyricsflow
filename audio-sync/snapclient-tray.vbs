' Launches snapclient-tray.ps1 with no console window.
' This is what the desktop shortcut points at.
Set sh = CreateObject("WScript.Shell")
sh.Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""C:\snapcast\snapclient-tray.ps1""", 0, False
