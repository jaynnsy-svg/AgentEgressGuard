Set fso = CreateObject("Scripting.FileSystemObject")
Set sh  = CreateObject("WScript.Shell")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
ps1 = dir & "\AgentEgressGuard.Gui.ps1"
extra = ""
If WScript.Arguments.Count > 0 Then
  If WScript.Arguments(0) = "-Watch" Then extra = " -Watch"
End If
cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & ps1 & """" & extra
sh.Run cmd, 0, False
