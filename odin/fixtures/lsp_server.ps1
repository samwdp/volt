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

while ($true) {
    $message = Read-Message
    if ($null -eq $message) {
        break
    }
    switch ($message.method) {
        'initialize' {
            Send-Message @{
                jsonrpc = '2.0'
                id = $message.id
                result = @{ capabilities = @{} }
            }
        }
        'textDocument/didOpen' {
            Send-Message @{
                jsonrpc = '2.0'
                method = 'textDocument/publishDiagnostics'
                params = @{
                    uri = 'file:///fixture.odin'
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
        }
        'textDocument/completion' {
            Send-Message @{
                jsonrpc = '2.0'
                id = $message.id
                result = @(@{ label = 'print'; insertText = 'print' })
            }
        }
        'textDocument/hover' {
            Send-Message @{
                jsonrpc = '2.0'
                id = $message.id
                result = @{
                    contents = @{ kind = 'plaintext'; value = 'fixture hover' }
                }
            }
        }
    }
}
