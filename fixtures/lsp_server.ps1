$ErrorActionPreference = 'Stop'
$InputStream = [Console]::OpenStandardInput()
$OutputStream = [Console]::OpenStandardOutput()
$Utf8 = [System.Text.UTF8Encoding]::new($false)

function Send-Message($Value) {
    $json = $Value | ConvertTo-Json -Compress -Depth 10
    $body = $Utf8.GetBytes($json)
    $header = $Utf8.GetBytes("Content-Length: $($body.Length)`r`n`r`n")
    $OutputStream.Write($header, 0, $header.Length)
    $OutputStream.Write($body, 0, $body.Length)
    $OutputStream.Flush()
}

function Read-Message {
    $header = [System.Collections.Generic.List[byte]]::new()
    while ($true) {
        $value = $InputStream.ReadByte()
        if ($value -lt 0) {
            return $null
        }
        $header.Add([byte]$value)
        $count = $header.Count
        if ($count -ge 4 -and
            $header[$count - 4] -eq 13 -and
            $header[$count - 3] -eq 10 -and
            $header[$count - 2] -eq 13 -and
            $header[$count - 1] -eq 10) {
            break
        }
    }
    $headerText = $Utf8.GetString($header.ToArray())
    if ($headerText -notmatch '(?im)^Content-Length:\s*(\d+)\s*$') {
        throw 'missing Content-Length'
    }
    $length = [int]$Matches[1]
    $body = [byte[]]::new($length)
    $offset = 0
    while ($offset -lt $length) {
        $read = $InputStream.Read($body, $offset, $length - $offset)
        if ($read -le 0) {
            throw 'unexpected EOF'
        }
        $offset += $read
    }
    return ($Utf8.GetString($body) | ConvertFrom-Json)
}

# Server-to-client request answered by the editor? Real servers (rust-analyzer) block on these.
# Its id deliberately equals the client's initialize id so a client that routes by id alone breaks.
$ConfigAnswered = $false
$DidOpenCount = 0

while ($true) {
    $message = Read-Message
    if ($null -eq $message) {
        break
    }
    if ($null -eq $message.method) {
        if ($message.id -eq 1) {
            $ConfigAnswered = $true
        }
        continue
    }
    switch ($message.method) {
        'initialize' {
            Send-Message @{
                jsonrpc = '2.0'
                id = $message.id
                result = @{ capabilities = @{
                    completionProvider = @{ triggerCharacters = @('.') }
                    documentFormattingProvider = $true
                    documentRangeFormattingProvider = $true
                } }
            }
            Send-Message @{
                jsonrpc = '2.0'
                id = 1
                method = 'workspace/configuration'
                params = @{ items = @(@{ section = 'fixture' }) }
            }
            [Console]::Error.WriteLine('fixture stderr line')
            [Console]::Error.Flush()
            Send-Message @{ jsonrpc = '2.0'; method = 'window/logMessage'; params = @{ type = 3; message = 'fixture log message' } }
        }
        'textDocument/didOpen' {
            $DidOpenCount += 1
            Send-Message @{
                jsonrpc = '2.0'
                method = 'textDocument/publishDiagnostics'
                params = @{
                    uri = $message.params.textDocument.uri
                    diagnostics = @(@{
                        range = @{
                            start = @{ line = 0; character = 0 }
                            end = @{ line = 0; character = 3 }
                        }
                        severity = 2
                        message = 'fixture diagnostic'
                    })
                }
            }
            # First open only: $/progress begin/report/end (no create requests — avoids stdio stalls).
            if ($DidOpenCount -eq 1) {
                foreach ($msg in @(
                    @{ jsonrpc = '2.0'; method = '$/progress'; params = @{ token = 'fixture/index'; value = @{ kind = 'begin'; title = 'Indexing'; message = 'Scanning workspace'; percentage = 12 } } },
                    @{ jsonrpc = '2.0'; method = '$/progress'; params = @{ token = 'fixture/roots'; value = @{ kind = 'begin'; title = 'Roots Scanned'; percentage = 40 } } },
                    @{ jsonrpc = '2.0'; method = '$/progress'; params = @{ token = 'fixture/index'; value = @{ kind = 'report'; message = 'Building symbol graph'; percentage = 58 } } },
                    @{ jsonrpc = '2.0'; method = '$/progress'; params = @{ token = 'fixture/index'; value = @{ kind = 'end'; message = 'Indexed workspace' } } },
                    @{ jsonrpc = '2.0'; method = '$/progress'; params = @{ token = 'fixture/roots'; value = @{ kind = 'end' } } }
                )) {
                    Send-Message $msg
                }
            }
        }
        'textDocument/completion' {
            # CompletionList shape (OLS / rust-analyzer); bare arrays also accepted by the client.
            Send-Message @{
                jsonrpc = '2.0'
                id = $message.id
                result = @{
                    isIncomplete = $false
                    items = @(
                        @{ label = 'print'; insertText = 'print' },
                        @{ label = 'sprint'; insertText = 'sprint' },
                        @{ label = 'println'; insertText = 'println' }
                    )
                }
            }
        }
        'textDocument/definition' {
            # Single Location: line 2 (zero-based), column 1 of the requesting document.
            Send-Message @{
                jsonrpc = '2.0'
                id = $message.id
                result = @{
                    uri = $message.params.textDocument.uri
                    range = @{
                        start = @{ line = 2; character = 1 }
                        end = @{ line = 2; character = 4 }
                    }
                }
            }
        }
        'textDocument/references' {
            # Two Locations: multiple results exercise the quickfix list.
            $uri = $message.params.textDocument.uri
            Send-Message @{
                jsonrpc = '2.0'
                id = $message.id
                result = @(
                    @{ uri = $uri; range = @{ start = @{ line = 0; character = 0 }; end = @{ line = 0; character = 3 } } },
                    @{ uri = $uri; range = @{ start = @{ line = 3; character = 2 }; end = @{ line = 3; character = 5 } } }
                )
            }
        }
        'textDocument/implementation' {
            # One-element Location[]: selecting it jumps without a list.
            Send-Message @{
                jsonrpc = '2.0'
                id = $message.id
                result = @(
                    @{ uri = $message.params.textDocument.uri; range = @{ start = @{ line = 1; character = 2 }; end = @{ line = 1; character = 4 } } }
                )
            }
        }
        'textDocument/rename' {
            $uri = $message.params.textDocument.uri
            $changes = @{}
            $changes[$uri] = @(@{ range = @{ start = @{ line = 0; character = 0 }; end = @{ line = 0; character = 3 } }; newText = $message.params.newName })
            Send-Message @{ jsonrpc = '2.0'; id = $message.id; result = @{ changes = $changes } }
        }
        'textDocument/rangeFormatting' {
            # Echoes the requested lines ("// range first-last", inclusive) so Plays can check the range.
            $line = $message.params.range.start.line
            $last = $message.params.range.end.line - 1
            Send-Message @{ jsonrpc = '2.0'; id = $message.id; result = @(@{ range = @{ start = @{ line = $line; character = 0 }; end = @{ line = $line; character = 0 } }; newText = "// range $line-$last`n" }) }
        }
        'textDocument/formatting' {
            Send-Message @{ jsonrpc = '2.0'; id = $message.id; result = @(@{ range = @{ start = @{ line = 0; character = 0 }; end = @{ line = 0; character = 0 } }; newText = "// fmt`n" }) }
        }
        'textDocument/codeAction' {
            $uri = $message.params.textDocument.uri
            $changes = @{}
            $changes[$uri] = @(@{ range = @{ start = @{ line = 0; character = 0 }; end = @{ line = 0; character = 0 } }; newText = "// fixed`n" })
            Send-Message @{ jsonrpc = '2.0'; id = $message.id; result = @(
                @{ title = 'Fix it'; kind = 'quickfix'; edit = @{ changes = $changes } },
                @{ title = 'Lazy fix'; kind = 'refactor'; data = @{ uri = $uri } }
            ) }
        }
        'codeAction/resolve' {
            $uri = $message.params.data.uri
            $changes = @{}
            $changes[$uri] = @(@{ range = @{ start = @{ line = 0; character = 0 }; end = @{ line = 0; character = 0 } }; newText = "// lazy`n" })
            Send-Message @{ jsonrpc = '2.0'; id = $message.id; result = @{ title = 'Lazy fix'; edit = @{ changes = $changes } } }
        }
        'textDocument/documentSymbol' {
            Send-Message @{ jsonrpc = '2.0'; id = $message.id; result = @(
                @{ name = 'main'; kind = 12; range = @{ start = @{ line = 1; character = 0 }; end = @{ line = 3; character = 0 } }; selectionRange = @{ start = @{ line = 1; character = 1 }; end = @{ line = 1; character = 2 } }; children = @(
                    @{ name = 'inner'; kind = 13; range = @{ start = @{ line = 2; character = 0 }; end = @{ line = 2; character = 1 } }; selectionRange = @{ start = @{ line = 2; character = 1 }; end = @{ line = 2; character = 2 } } }
                ) }
            ) }
        }
        'workspace/symbol' {
            Send-Message @{ jsonrpc = '2.0'; id = $message.id; result = @() }
        }
        'textDocument/hover' {
            Send-Message @{
                jsonrpc = '2.0'
                id = $message.id
                result = @{
                    contents = @{ kind = 'plaintext'; value = $(if ($ConfigAnswered) { 'fixture hover' } else { 'configuration request unanswered' }) }
                }
            }
        }
    }
}
