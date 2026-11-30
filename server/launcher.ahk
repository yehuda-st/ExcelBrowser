#Requires AutoHotkey v2.0
#SingleInstance Off
#Include vendor\HttpServer.ahk
#Include RecordStore.ahk

Persistent()
config := A_ScriptDir "\config.ini"
activeProfile := StrLower(ReadUtf8Ini(A_ScriptDir "\profile.ini", "Profile", "Active", ""))
if !RegExMatch(activeProfile, "^[a-z0-9_-]+$") || ReadUtf8Ini(config, "Data." activeProfile, "PatientsFile", "") = "" || ReadUtf8Ini(config, "Data." activeProfile, "DischargeRecordsFile", "") = "" {
    LogDiagnostic("startup", "INVALID_PROFILE", "Configure server/profile.ini with a valid [Profile] Active value")
    FileAppend("Missing or invalid data profile; configure server/profile.ini.`n", "**")
    ExitApp(2)
}
dataSection := "Data." activeProfile
port := Integer(ReadUtf8Ini(config, "Server", "Port", "8766"))
if port < 1025 || port > 65535
    throw Error("Invalid server port")
baseUrl := "http://127.0.0.1:" port "/"
server := HttpServer()
try server.Add(baseUrl, HandleRequest)
catch OSError as err {
    if err.Number = 183 && IsDischargeServer(baseUrl) {
        if StrLower(ReadUtf8Ini(config, "Server", "AutoOpenBrowser", "true")) = "true"
            OpenBrowser(baseUrl)
        ExitApp()
    }
    try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " Startup failed: " baseUrl " " err.Message "`n", A_ScriptDir "\server.log", "UTF-8")
    MsgBox("Unable to start discharge server at " baseUrl "`n" err.Message, "Discharge server", "Iconx")
    ExitApp(1)
}
LogDiagnostic("startup", "OK", "port=" port " profile=" activeProfile)
lastHeartbeat := A_TickCount
seenHeartbeat := false
clients := Map()
imports := Map()
OnExit(CleanupImports)
closeDeadline := 0
SetTimer(CheckIdle, 1000)
if StrLower(ReadUtf8Ini(config, "Server", "AutoOpenBrowser", "true")) = "true"
    OpenBrowser(baseUrl)

HandleRequest(req, rsp) {
    rsp["Cache-Control"] := "no-store"
    rsp["X-Content-Type-Options"] := "nosniff"
    if req.Verb = "POST" && req.AbsPath = "/api/import" {
        Critical("On")
        ImportCensus(req, rsp)
        return
    }
    if req.Verb = "POST" && req.AbsPath = "/api/import-commit" {
        Critical("On")
        CommitCensus(req, rsp)
        return
    }
    if req.Verb = "POST" && req.AbsPath = "/api/shutdown" {
        ShutdownServer(req, rsp)
        return
    }
    if req.Verb = "POST" && req.AbsPath = "/api/close" {
        CloseClient(req, rsp)
        return
    }
    if req.Verb = "POST" && req.AbsPath = "/api/records" {
        Critical("On")
        SaveRecord(req, rsp)
        return
    }
    if req.Verb != "GET" {
        rsp("Method not allowed", 405)
        return
    }
    if req.AbsPath = "/api/heartbeat" {
        Heartbeat(req, rsp)
        return
    }
    if req.AbsPath = "/api/health" {
        rsp["Content-Type"] := "application/json"
        rsp('{"status":"ok","application":"ExcelBrowser"}')
        return
    }
    if req.AbsPath = "/api/patients" || req.AbsPath = "/api/records" {
        ServeCsv(req, rsp)
        return
    }
    path := req.AbsPath = "/" ? "/index.html" : req.AbsPath
    ; Only serve application assets, never arbitrary filesystem paths.
    if !RegExMatch(path, "^/(?:index\.html|discharge-data-adapter\.js|icon\.png|src/(?:[A-Za-z0-9_-]+/)*[A-Za-z0-9_-]+\.js)$") {
        rsp("Not found", 404)
        return
    }
    file := A_ScriptDir "\..\docs" StrReplace(path, "/", "\")
    if !FileExist(file) {
        rsp("Not found", 404)
        return
    }
    SplitPath(file, , , &ext)
    mime := Map("html", "text/html", "js", "text/javascript", "png", "image/png")
    rsp["Content-Type"] := mime[ext]
    rsp(HttpServer.File(file))
}

ServeCsv(req, rsp) {
    global config, baseUrl, dataSection
    ; Require the application client header and reject cross-origin requests.
    if req.Headers.Get("X-Discharge-Client", "") != "1"
        || (req.Headers.Has("Origin") && req.Headers["Origin"] != RTrim(baseUrl, "/"))
        || req.Headers.Get("Sec-Fetch-Site", "same-origin") = "cross-site" {
        rsp("Forbidden", 403)
        return
    }
    key := req.AbsPath = "/api/patients" ? "PatientsFile" : "DischargeRecordsFile"
    try {
        file := Trim(ReadUtf8Ini(config, dataSection, key, ""), " `t" Chr(34))
        if file = "" {
            LogDiagnostic("data-read", "NOT_CONFIGURED", key)
            rsp("Data file not configured", 503)
            return
        }
        if !RegExMatch(file, "i)^(?:[A-Z]:\\|\\\\)")
            file := A_ScriptDir "\" file
        if key = "PatientsFile" && DirExist(file)
            file := LatestCensus(file)
        if !FileExist(file) {
            SplitPath(file, , &parent)
            root := RegExMatch(file, "i)^[A-Z]:") ? SubStr(file, 1, 3) : ""
            LogDiagnostic("data-read", "FILE_NOT_FOUND", key " path=" file " parentExists=" (DirExist(parent) ? "yes" : "no") " driveExists=" (root = "" ? "n/a" : (DirExist(root) ? "yes" : "no")))
            rsp("Data file unavailable", 503)
            return
        }
        stamp := FileGetTime(file, "M")
        csv := key = "PatientsFile" ? ReadCensus(file) : FileRead(file, "UTF-8")
        if stamp != FileGetTime(file, "M") {
            LogDiagnostic("data-read", "FILE_CHANGED", key)
            rsp("Data file changed during read", 503)
            return
        }
        if key = "PatientsFile"
            rsp["X-Census-Date"] := FormatTime(stamp, "yyyy-MM-dd")
        rsp["X-File-Modified"] := FormatTime(stamp, "yyyy-MM-dd HH:mm:ss")
        SplitPath(file, &fileName)
        rsp["X-File-Name"] := EncodeHeader(fileName)
        rsp["Content-Type"] := "text/csv"
        LogDiagnostic("data-read", "OK", key " bytes=" (StrPut(csv, "UTF-8") - 1))
        rsp(csv)
    } catch as err {
        LogDiagnostic("data-read", "READ_ERROR", key " type=" Type(err) " line=" err.Line)
        rsp("Unable to read data file", 503)
    }
}

SaveRecord(req, rsp) {
    global config, baseUrl, dataSection
    if req.Headers.Get("X-Discharge-Client", "") != "1"
        || req.Headers.Get("Origin", "") != RTrim(baseUrl, "/")
        || req.Headers.Get("Sec-Fetch-Site", "same-origin") = "cross-site" {
        rsp("Forbidden", 403)
        return
    }
    if !RegExMatch(req.Headers.Get("Content-Type", ""), "i)^application/json(?:;|$)") {
        rsp("JSON required", 400)
        return
    }
    try {
        if !(req.Body is Buffer) || req.Body.Size > 65536 {
            rsp("Invalid request body", 400)
            return
        }
        try payload := JSON.parse(StrGet(req.Body, "UTF-8"))
        catch {
            rsp("Invalid JSON", 400)
            return
        }
        file := ReadUtf8Ini(config, dataSection, "DischargeRecordsFile", "")
        if file = "" {
            rsp("Data file not configured", 503)
            return
        }
        if !RegExMatch(file, "i)^(?:[A-Z]:\\|\\\\)")
            file := A_ScriptDir "\" file
        if !FileExist(file) {
            rsp("Data file unavailable", 503)
            return
        }
        status := AppendRecord(file, payload)
        rsp["Content-Type"] := "application/json"
        rsp(status = 201 ? '{"status":"saved"}' : '{"status":"rejected"}', status)
    } catch {
        rsp("Unable to save record", 503)
    }
}

Heartbeat(req, rsp) {
    global lastHeartbeat, seenHeartbeat, baseUrl, clients, closeDeadline
    if req.Headers.Get("X-Discharge-Client", "") != "1"
        || req.Headers.Get("Sec-Fetch-Site", "same-origin") = "cross-site"
        || (req.Headers.Has("Origin") && req.Headers["Origin"] != RTrim(baseUrl, "/")) {
        rsp("Forbidden", 403)
        return
    }
    id := req.Headers.Get("X-Discharge-Tab", "")
    if RegExMatch(id, "^[a-f0-9-]{36}$") {
        clients[id] := A_TickCount
        closeDeadline := 0
    }
    lastHeartbeat := A_TickCount
    seenHeartbeat := true
    rsp["Content-Type"] := "application/json"
    rsp('{"status":"ok"}')
}

CheckIdle() {
    global lastHeartbeat, seenHeartbeat, config, clients, closeDeadline
    ; Opt-in: browsers can throttle timers while backgrounded.
    if StrLower(ReadUtf8Ini(config, "Server", "ExitWhenIdle", "false")) != "true"
        return
    if closeDeadline && A_TickCount >= closeDeadline && clients.Count = 0
        ExitApp()
    if seenHeartbeat && A_TickCount - lastHeartbeat > 300000
        ExitApp()
}

CloseClient(req, rsp) {
    global clients, closeDeadline, baseUrl, config
    if req.Headers.Get("X-Discharge-Client", "") != "1"
        || req.Headers.Get("Origin", "") != RTrim(baseUrl, "/")
        || req.Headers.Get("Sec-Fetch-Site", "same-origin") = "cross-site" {
        rsp("Forbidden", 403)
        return
    }
    id := req.Headers.Get("X-Discharge-Tab", "")
    if !RegExMatch(id, "^[a-f0-9-]{36}$") {
        rsp("Invalid tab", 400)
        return
    }
    if clients.Has(id) {
        clients.Delete(id)
        if clients.Count = 0 && StrLower(ReadUtf8Ini(config, "Server", "ExitWhenIdle", "false")) = "true"
            closeDeadline := A_TickCount + 5000
    }
    rsp("OK")
}

IsDischargeServer(url) {
    try {
        http := ComObject("WinHttp.WinHttpRequest.5.1")
        http.SetTimeouts(1000, 1000, 1000, 1000)
        http.SetProxy(1)
        http.Open("GET", url "api/health", false)
        http.Send()
        return http.Status = 200 && InStr(http.ResponseText, '"application":"ExcelBrowser"')
    } catch {
        return false
    }
}

ShutdownServer(req, rsp) {
    global baseUrl
    if req.Headers.Get("X-Discharge-Client", "") != "1"
        || req.Headers.Get("Origin", "") != RTrim(baseUrl, "/")
        || req.Headers.Get("Sec-Fetch-Site", "same-origin") = "cross-site" {
        rsp("Forbidden", 403)
        return
    }
    rsp("OK")
    SetTimer(() => ExitApp(), -1000)
}

OpenBrowser(url) {
    global config, dataSection
    mode := StrLower(ReadUtf8Ini(config, "Browser", "Mode", "App"))
    if mode = "default" {
        Run(url)
        return
    }
    if mode != "app"
        throw Error("Invalid Browser Mode: " mode)
    exe := ReadUtf8Ini(config, "Browser", "Executable", "chrome.exe")
    if exe = "chrome.exe" {
        for candidate in [A_ProgramFiles "\Google\Chrome\Application\chrome.exe", EnvGet("ProgramFiles(x86)") "\Google\Chrome\Application\chrome.exe", EnvGet("LOCALAPPDATA") "\Google\Chrome\Application\chrome.exe"] {
            if FileExist(candidate) {
                exe := candidate
                break
            }
        }
    }
    SplitPath(exe, &exeName)
    ; Serialize window lookup and creation across concurrent launcher invocations.
    mutex := DllCall("CreateMutexW", "Ptr", 0, "Int", 0, "Str", "Local\ExcelBrowserWindow-" RegExReplace(url, "[^a-zA-Z0-9]", "_"), "Ptr")
    if !mutex
        throw OSError()
    acquired := false
    try {
        result := DllCall("WaitForSingleObject", "Ptr", mutex, "UInt", 20000, "UInt")
        if result != 0 && result != 128
            return
        acquired := true
        SetTitleMatchMode(2)
        selector := "מעקב שחרורים ahk_exe " exeName
        hwnd := WinExist(selector)
        if !hwnd
            hwnd := WinExist("לוח שחרורים מתוכנן ahk_exe " exeName)
        try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " Window lookup: " hwnd " (" exeName ")`n", A_ScriptDir "\server.log", "UTF-8")
        if hwnd {
            if WinGetMinMax(hwnd) = -1
                WinRestore(hwnd)
            WinActivate(hwnd)
            return
        }
        Run('"' exe '" --app="' url '"')
        WinWait(selector, , 12)
    }
    catch as err {
        MsgBox("Unable to open browser app: " err.Message "`nOpening default browser instead.", "Discharge server")
        Run(url)
    } finally {
        if acquired
            DllCall("ReleaseMutex", "Ptr", mutex)
        DllCall("CloseHandle", "Ptr", mutex)
    }
}

LogDiagnostic(stage, code, detail := "") {
    try {
        path := A_ScriptDir "\server.log"
        if FileExist(path) && FileGetSize(path) > 1048576 {
            try FileMove(path, path ".old", 1)
        }
        FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " " stage " " code " " detail "`n", path, "UTF-8")
    }
}

ReadUtf8Ini(path, section, key, fallback := "") {
    if !FileExist(path)
        return fallback
    active := ""
    for raw in StrSplit(FileRead(path, "UTF-8"), "`n", "`r") {
        line := Trim(raw, " `t" Chr(0xFEFF))
        if line = "" || SubStr(line, 1, 1) = ";" || SubStr(line, 1, 1) = "#"
            continue
        if RegExMatch(line, "^\[([^\]]+)\]$", &m) {
            active := Trim(m[1])
            continue
        }
        if StrLower(active) != StrLower(section)
            continue
        pos := InStr(line, "=")
        if !pos || StrLower(Trim(SubStr(line, 1, pos - 1))) != StrLower(key)
            continue
        value := Trim(SubStr(line, pos + 1))
        if StrLen(value) >= 2 && SubStr(value, 1, 1) = Chr(34) && SubStr(value, -1) = Chr(34)
            value := SubStr(value, 2, StrLen(value) - 2)
        return value
    }
    return fallback
}

LatestCensus(folder) {
    best := "", stamp := ""
    Loop Files folder "\*", "F" {
        if SubStr(A_LoopFileName, 1, 2) = "~$" || SubStr(A_LoopFileName, 1, 1) = "." || !RegExMatch(A_LoopFileName, "i)\.(csv|xlsx|xls)$")
            continue
        if A_LoopFileTimeModified > stamp || (A_LoopFileTimeModified = stamp && A_LoopFileFullPath > best)
            best := A_LoopFileFullPath, stamp := A_LoopFileTimeModified
    }
    if best = ""
        throw Error("No supported census files")
    return best
}

ReadCensus(file) {
    if RegExMatch(file, "i)\.csv$")
        return FileRead(file, "UTF-8")
    if !RegExMatch(file, "i)\.xlsx?$")
        throw Error("Unsupported census format")
    excel := ComObject("Excel.Application")
    book := ""
    try {
        excel.DisplayAlerts := false
        excel.AutomationSecurity := 3
        excel.EnableEvents := false
        book := excel.Workbooks.Open(file, 0, true)
        sheet := book.Worksheets(1)
        used := sheet.UsedRange
        if used.Rows.Count > 10000 || used.Columns.Count > 200
            throw Error("Census sheet too large")
        csv := ""
        Loop used.Rows.Count {
            row := A_Index, line := ""
            Loop used.Columns.Count {
                cell := used.Cells(row, A_Index)
                value := cell.Text
                line .= (A_Index = 1 ? "" : ",") Chr(34) StrReplace(value, Chr(34), Chr(34) Chr(34)) Chr(34)
            }
            csv .= line "`r`n"
        }
        return csv
    } finally {
        if IsObject(book)
            try book.Close(false)
        excel.Quit()
    }
}

EncodeHeader(value) {
    buf := Buffer(StrPut(value, "UTF-8"))
    StrPut(value, buf, "UTF-8")
    out := ""
    Loop buf.Size - 1
        out .= Format("%{:02X}", NumGet(buf, A_Index - 1, "UChar"))
    return out
}

ImportAuthorized(req) {
    global baseUrl
    return req.Headers.Get("X-Discharge-Client", "") = "1"
        && req.Headers.Get("Origin", "") = RTrim(baseUrl, "/")
        && req.Headers.Get("Sec-Fetch-Site", "same-origin") != "cross-site"
}

ImportCensus(req, rsp) {
    global imports
    if !ImportAuthorized(req) {
        rsp("Forbidden", 403)
        return
    }
    id := req.Headers.Get("X-Import-ID", "")
    ext := StrLower(req.Headers.Get("X-Import-Extension", ""))
    if !RegExMatch(id, "^[a-f0-9-]{36}$") || !RegExMatch(ext, "^(csv|xlsx|xls)$") || !(req.Body is Buffer) || req.Body.Size > 10485760 || req.Body.Size = 0 {
        rsp("Invalid import", 400)
        return
    }
    file := A_Temp "\ExcelBrowser-" id "." ext
    try {
        if imports.Has(id) || FileExist(file)
            throw Error("Duplicate import")
        f := FileOpen(file, "w")
        try f.RawWrite(req.Body)
        finally f.Close()
        imports[id] := file
        csv := ReadCensus(file)
        rsp["Content-Type"] := "text/csv"
        rsp(csv)
    } catch as err {
        if imports.Has(id) {
            try FileDelete(imports[id])
            imports.Delete(id)
        }
        LogDiagnostic("import", "READ_ERROR", "type=" Type(err) " line=" err.Line)
        rsp("Import read failed", 422)
    }
}

CommitCensus(req, rsp) {
    global imports, config, dataSection
    if !ImportAuthorized(req) {
        rsp("Forbidden", 403)
        return
    }
    id := req.Headers.Get("X-Import-ID", "")
    if !imports.Has(id) {
        rsp("Import not found", 404)
        return
    }
    file := imports[id]
    try {
        if req.Headers.Get("X-Import-Persist", "") = "1" {
            dest := ReadUtf8Ini(config, dataSection, "PatientsFile", "")
            if dest = ""
                throw Error("PatientsFile not configured")
            if !RegExMatch(dest, "i)^(?:[A-Z]:\\|\\\\)")
                dest := A_ScriptDir "\" dest
            if DirExist(dest)
                dest .= "\pat_list_" FormatTime(, "yyyyMMdd_HHmmss") "_" id ".csv"
            if !RegExMatch(dest, "i)\.csv$")
                throw Error("Persistent census must be CSV")
            SplitPath(dest, , &folder)
            if !DirExist(folder)
                throw Error("Destination folder does not exist")
            stamp := req.Headers.Get("X-Import-Modified", "")
            if !RegExMatch(stamp, "^\d{14}$")
                throw Error("Invalid source timestamp")
            staged := folder "\." id ".tmp"
            try {
                csv := ReadCensus(file)
                FileAppend(csv, staged, "UTF-8")
                FileSetTime(stamp, staged, "M")
                if !DllCall("MoveFileExW", "Str", staged, "Str", dest, "UInt", 9)
                    throw OSError()
            } finally {
                if FileExist(staged)
                    try FileDelete(staged)
            }
        }
        rsp("OK")
    } catch as err {
        LogDiagnostic("import", "SAVE_ERROR", "type=" Type(err) " line=" err.Line)
        detail := err is OSError ? (err.Number = 5 ? "Access denied" : "Windows error " err.Number) : err.Message
        rsp("Import save failed: " detail, 503)
    } finally {
        try FileDelete(file)
        imports.Delete(id)
    }
}

CleanupImports(*) {
    global imports
    for id, file in imports
        try FileDelete(file)
}
