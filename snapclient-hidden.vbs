' Launches snapclient.exe with no console window, and tees its output to a log.
' The Snapclient scheduled task runs this instead of snapclient.exe directly.
' Logs: C:\snapcast\client.log  (tray menu -> View logs)
Set sh = CreateObject("WScript.Shell")
sh.Run "cmd /c ""C:\snapcast\snapclient.exe -h z-mac.local --hostID rog > C:\snapcast\client.log 2>&1""", 0, False
