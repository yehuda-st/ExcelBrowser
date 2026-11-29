#Requires AutoHotkey v2.0
try {
    f := FileOpen(A_Args[1], "a -rwd")
    if !IsObject(f)
        throw Error("Lock denied")
    f.Close()
    FileAppend("ACQUIRED", "*")
    ExitApp(0)
} catch {
    FileAppend("DENIED", "*")
    ExitApp(1)
}
