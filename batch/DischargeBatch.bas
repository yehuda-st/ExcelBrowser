Attribute VB_Name = "DischargeBatch"
Option Explicit

' Returns raw JSON from the batch CLI. Raises an error on failure.
Public Function UpdateDischarges(ByVal Patients As ListObject, _
    ByVal PatientIDColumn As String, ByVal AdmissionDateColumn As String, _
    ByVal DischargeDateColumn As String, ByVal Signer As String, _
    Optional ByVal PatientNameColumn As String = "", _
    Optional ByVal DryRun As Boolean = False, _
    Optional ByVal NodeExe As String = "node.exe", _
    Optional ByVal CliPath As String = "") As String

    Dim ids As Long, admissions As Long, discharges As Long, names As Long
    Dim r As ListRow, id As Variant, d As Variant, item As String, payload As String
    Dim fso As Object, shell As Object, folder As String, inputPath As String
    Dim outputPath As String, errorPath As String, command As String, rc As Long
    Dim errNumber As Long, errText As String, stage As String
    On Error GoTo Failed
    stage = "Validate table"
    If Len(Trim$(Signer)) = 0 Then Err.Raise 5, , "Signer is required"
    ids = Patients.ListColumns(PatientIDColumn).Index
    admissions = Patients.ListColumns(AdmissionDateColumn).Index
    discharges = Patients.ListColumns(DischargeDateColumn).Index
    If Len(PatientNameColumn) > 0 Then names = Patients.ListColumns(PatientNameColumn).Index
    payload = "{""signer"":" & JsonString(Signer) & ",""patients"":["
    For Each r In Patients.ListRows
        d = r.Range.Cells(1, discharges).Value
        If IsError(d) Then Err.Raise 5, , "Invalid discharge date at row " & r.Index
            id = r.Range.Cells(1, ids).Value2
            If VarType(id) <> vbString Then Err.Raise 5, , "Patient ID must be text at row " & r.Index
            If Len(Trim$(id)) = 0 Then Err.Raise 5, , "Empty patient ID at row " & r.Index
            item = "{""PatientID"":" & JsonString(CStr(id)) _
                & ",""AdmissionDate"":" & JsonString(IsoDate(r.Range.Cells(1, admissions).Value)) _
                & ",""DischargeDate"":" & JsonString(OptionalIsoDate(d))
            If names > 0 Then item = item & ",""PatientName"":" & JsonString(CStr(r.Range.Cells(1, names).Value2))
            If Right$(payload, 1) <> "[" Then payload = payload & ","
            payload = payload & item & "}"
    Next r
    If Right$(payload, 1) = "[" Then Err.Raise 5, , "No patient rows"
    payload = payload & "]}"
    stage = "Prepare temporary files"
    Set fso = CreateObject("Scripting.FileSystemObject")
    Set shell = CreateObject("WScript.Shell")
    If Len(CliPath) = 0 Then CliPath = ThisWorkbook.Path & "\batch\cli.mjs"
    If Not fso.FileExists(CliPath) Then Err.Raise 53, , "Batch CLI not found: " & CliPath
    folder = fso.BuildPath(fso.GetSpecialFolder(2), fso.GetTempName)
    fso.CreateFolder folder
    inputPath = fso.BuildPath(folder, "input.json")
    outputPath = fso.BuildPath(folder, "output.json")
    errorPath = fso.BuildPath(folder, "error.txt")
    stage = "Write input JSON"
    WriteUtf8 inputPath, payload
    command = QuoteArg(NodeExe) & " " & QuoteArg(CliPath) & " update --input " & QuoteArg(inputPath)
    If DryRun Then command = command & " --dry-run"
    command = command & " --output " & QuoteArg(outputPath) & " --error-output " & QuoteArg(errorPath)
    stage = "Run Node directly"
    rc = shell.Run(command, 0, True)
    If rc <> 0 Then
        errText = "Batch failed (" & rc & ")"
        If fso.FileExists(errorPath) Then errText = errText & ": " & ReadUtf8(errorPath)
        Err.Raise vbObjectError + 101, , errText
    End If
    stage = "Read output JSON"
    UpdateDischarges = ReadUtf8(outputPath)
    stage = "Clean temporary files"
    fso.DeleteFolder folder, True
    Exit Function
Failed:
    errNumber = Err.Number
    errText = stage & ": " & Err.Description
    On Error Resume Next
    If Len(folder) > 0 Then fso.DeleteFolder folder, True
    On Error GoTo 0
    Err.Raise errNumber, "UpdateDischarges", errText
End Function

Private Function OptionalIsoDate(ByVal v As Variant) As String
    If Len(Trim$(CStr(v))) = 0 Then Exit Function
    OptionalIsoDate = IsoDate(v)
End Function

Private Function IsoDate(ByVal v As Variant) As String
    Dim s As String, d As Date
    If IsError(v) Then Err.Raise 5, , "Invalid date"
    If VarType(v) = vbDate Then
        d = v
    ElseIf VarType(v) = vbString Then
        s = v
        If Not s Like "####-##-##" Then Err.Raise 5, , "Use Excel dates or YYYY-MM-DD"
        d = DateSerial(CInt(Left$(s, 4)), CInt(Mid$(s, 6, 2)), CInt(Right$(s, 2)))
        If Format$(d, "yyyy-mm-dd") <> s Then Err.Raise 5, , "Invalid ISO date"
    Else
        Err.Raise 5, , "Use Excel dates or YYYY-MM-DD"
    End If
    IsoDate = Format$(d, "yyyy-mm-dd")
End Function

Private Function JsonString(ByVal s As String) As String
    Dim i As Long, c As Long, ch As String, result As String
    For i = 1 To Len(s)
        ch = Mid$(s, i, 1)
        c = AscW(ch) And &HFFFF&
        Select Case c
            Case 34, 92: result = result & "\" & ch
            Case 0 To 31: result = result & "\u" & Right$("0000" & Hex$(c), 4)
            Case Else: result = result & ch
        End Select
    Next i
    JsonString = """" & result & """"
End Function

Private Function QuoteArg(ByVal s As String) As String
    If InStr(s, """") Or InStr(s, "%") Or InStr(s, vbCr) Or InStr(s, vbLf) Then Err.Raise 5, , "Unsupported character in command path"
    QuoteArg = """" & s & """"
End Function

Private Sub WriteUtf8(ByVal path As String, ByVal value As String)
    Dim stream As Object
    Set stream = CreateObject("ADODB.Stream")
    stream.Type = 2
    stream.Charset = "utf-8"
    stream.Open
    stream.WriteText value
    stream.SaveToFile path, 2
    stream.Close
End Sub

Private Function ReadUtf8(ByVal path As String) As String
    Dim stream As Object
    Set stream = CreateObject("ADODB.Stream")
    stream.Type = 2
    stream.Charset = "utf-8"
    stream.Open
    stream.LoadFromFile path
    ReadUtf8 = stream.ReadText
    stream.Close
End Function
