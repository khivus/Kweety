#Requires AutoHotkey v2.0
#ClipboardTimeout 50
#Include ..\lib\Paste.ahk
#Include ..\lib\Rich.ahk

; Explicit integration check. No target windows or keyboard input are used.
; It briefly sets demo data, then restores the original multi-format clipboard.
original := ClipboardAll()
paste := KweetyPaste()
try {
    rich := KweetyRich.FromRuns([{Text: "Проверка 😀`nВторая строка", Color: "FF0000", Bold: true, Italic: true, Underline: false}])
    if !paste.Prepare(rich.Text, rich.Rtf, rich.Html)
        throw Error("Не удалось подготовить HTML/RTF-буфер.")
    if !(A_Clipboard == KweetyPaste.ClipboardText(rich.Text))
        throw Error("Обычный текст буфера не совпал.")
    html := KweetyWindowsClipboard.ReadFormat("HTML Format", "UTF-8")
    rtf := KweetyWindowsClipboard.ReadFormat("Rich Text Format", "CP0")
    if !InStr(html, rich.Html) || !InStr(rtf, "\red255\green0\blue0;")
        throw Error("HTML или RTF не прочитан из системного буфера.")
    if !paste.Restore()
        throw Error("Буфер занят при восстановлении.")
    hidden := Gui()
    editor := KweetyRichEdit(hidden, "w500 h100", {Text: "before after"})
    editor.Select(7, 7)
    paste.Clipboard.Write("https://example.com/?x=1&y=2")
    if !editor.PasteFormatted()
        throw Error("Pasting a plain URL should create a formatted link")
    pastedLink := editor.Export()
    if pastedLink.Text != "before https://example.com/?x=1&y=2after"
        || !InStr(pastedLink.Html, 'href="https://example.com/?x=1&amp;y=2"')
        throw Error("Pasted URL did not become a hyperlink at the caret")
    linked := KweetyRich.FromRuns(KweetyRich.HtmlRuns('<a href="https://example.org">https://example.com</a>'))
    paste.Clipboard.WriteRich(linked.Text, linked.Rtf, linked.Html)
    editor.Select(0, -1)
    editor.PasteFormatted()
    if !InStr(editor.Export().Html, 'href="https://example.org"')
        throw Error("Pasting a linked URL label replaced its original destination")
    hidden.Destroy()
    history := KweetyHistory()
    Sleep(250)
    history.Items := []
    for index, value in ["Kweety history A", "Kweety history B", "Kweety history C"] {
        A_Clipboard := value
        deadline := A_TickCount + 1000
        while history.Items.Length < index && A_TickCount < deadline
            Sleep(20)
        if history.Items.Length != index
            throw Error("Clipboard observer did not record copy " index)
    }
    A_Clipboard := "Kweety history C"
    Sleep(250)
    if history.Items.Length != 3
        throw Error("Repeated newest clipboard content shifted history indexes")
    if !paste.Prepare("Internal expansion")
        throw Error("Cannot prepare internal expansion")
    if !paste.HasStagedClipboard()
        throw Error("A template paste must activate the regular paste guard")
    if paste.ReadText() != "Kweety history C"
        throw Error("Clipboard field read Kweety's temporary expansion")
    Sleep(100)
    paste.Restore()
    Sleep(100)
    if history.Items.Length != 3
        throw Error("Internal clipboard changes polluted history")
    for index, expected in ["Kweety history C", "Kweety history B", "Kweety history A"] {
        if KweetyWindowsClipboard.SnapshotText(history.Get(index)) != expected || paste.ReadText() != "Kweety history C"
            throw Error("Reading a numbered history field changed the clipboard")
        if !paste.PrepareSnapshot(history.Get(index)) || !paste.HasStagedClipboard() || A_Clipboard != expected
            throw Error("Wrong clipboard entry at history index " index)
        paste.Restore()
        Sleep(100)
        if A_Clipboard != "Kweety history C" || history.Items.Length != 3
            throw Error("History paste changed current clipboard or history ordering")
    }
    alternate := KweetyHistory(false)
    Critical("On")
    try {
        for value in ["Alternate A", "Alternate B"]
            alternate.Remember(paste.CopySnapshot(() => (A_Clipboard := value)))
        alternate.Remember(paste.CopySnapshot(() => paste.Clipboard.WriteRich(rich.Text, rich.Rtf, rich.Html)))
        if paste.CopySnapshot(() => 0)
            throw Error("Empty copy returned an alternate entry")
    } finally Critical("Off")
    Sleep(100)
    if A_Clipboard != "Kweety history C" || history.Items.Length != 3 || alternate.Items.Length != 3
        throw Error("Alternate copy changed the regular clipboard or history")
    if KweetyWindowsClipboard.SnapshotText(alternate.Get(2)) != "Alternate B"
        throw Error("Alternate history field returned the wrong copy")
    if KweetyPaste.ClipboardText(KweetyWindowsClipboard.SnapshotText(alternate.Get(1))) != KweetyPaste.ClipboardText(rich.Text)
        throw Error("Rich history field did not return plain multiline Unicode text")
    imageOnly := Buffer(13, 0)
    NumPut("UInt", 8, "UInt", 1, imageOnly) ; A non-text format in ClipboardAll storage.
    if KweetyWindowsClipboard.SnapshotText(imageOnly) != ""
        throw Error("Non-text history entry returned text")
    if !paste.PrepareSnapshot(alternate.Get(2)) || !paste.HasStagedClipboard() || A_Clipboard != "Alternate B"
        throw Error("Alternate history did not retain its previous copy")
    if !paste.PrepareSnapshot(alternate.Get(1)) || KweetyPaste.ClipboardText(A_Clipboard) != KweetyPaste.ClipboardText(rich.Text)
        throw Error("Alternate clipboard did not retain its newest text")
    if !InStr(KweetyWindowsClipboard.ReadFormat("HTML Format", "UTF-8"), rich.Html)
        throw Error("Alternate clipboard did not retain HTML")
    if !InStr(KweetyWindowsClipboard.ReadFormat("Rich Text Format"), "\red255\green0\blue0;")
        throw Error("Alternate clipboard did not retain RTF")
    paste.Restore()
    Sleep(100)
    if A_Clipboard != "Kweety history C" || history.Items.Length != 3
        throw Error("Alternate paste changed the regular clipboard or history")
    OnClipboardChange(history.Handler, 0)
    paste.Clipboard.Restore(original)
    FileAppend("PASS: Windows clipboard formats, URL paste, history ordering, alternate history isolation and clipboard restoration`n", "*", "UTF-8")
    ExitApp(0)
} catch as err {
    paste.Restore()
    try paste.Clipboard.Restore(original)
    FileAppend(err.Message "`n" err.Stack "`n", "**", "UTF-8")
    ExitApp(1)
}
