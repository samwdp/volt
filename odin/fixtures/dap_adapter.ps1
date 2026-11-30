$ErrorActionPreference = 'Stop'
$InputStream = [Console]::OpenStandardInput()
$OutputStream = [Console]::OpenStandardOutput()
$Utf8 = [System.Text.UTF8Encoding]::new($false)
$Seq = 0

# A scripted Debug Adapter for Plays: stops at the first breakpoint, steps one line per `next`,
# reports one local, and on `continue` prints output and exits with code 3. With no breakpoint the
# program "runs" until `pause`, which stops it on line 3 of the launched program. The launch
# arguments are echoed in the first output line so Plays can check a restart reuses them.

function Send-Message($Value) {
    $script:Seq += 1
    $Value['seq'] = $script:Seq
    $json = $Value | ConvertTo-Json -Compress -Depth 10
    $body = $Utf8.GetBytes($json)
    $header = $Utf8.GetBytes("Content-Length: $($body.Length)`r`n`r`n")
    $OutputStream.Write($header, 0, $header.Length)
    $OutputStream.Write($body, 0, $body.Length)
    $OutputStream.Flush()
}

function Respond($Request, $Body) {
    $response = @{ type = 'response'; request_seq = $Request.seq; success = $true; command = $Request.command }
    if ($null -ne $Body) { $response['body'] = $Body }
    Send-Message $response
}

function Send-Event($Name, $Body) {
    Send-Message @{ type = 'event'; event = $Name; body = $Body }
}

function Read-Message {
    $header = [System.Collections.Generic.List[byte]]::new()
    while ($true) {
        $value = $InputStream.ReadByte()
        if ($value -lt 0) { return $null }
        $header.Add([byte]$value)
        $count = $header.Count
        if ($count -ge 4 -and $header[$count - 4] -eq 13 -and $header[$count - 3] -eq 10 -and $header[$count - 2] -eq 13 -and $header[$count - 1] -eq 10) { break }
    }
    $headerText = $Utf8.GetString($header.ToArray())
    if ($headerText -notmatch '(?im)^Content-Length:\s*(\d+)\s*$') { throw 'missing Content-Length' }
    $length = [int]$Matches[1]
    $body = [byte[]]::new($length)
    $offset = 0
    while ($offset -lt $length) {
        $read = $InputStream.Read($body, $offset, $length - $offset)
        if ($read -le 0) { throw 'unexpected EOF' }
        $offset += $read
    }
    return ($Utf8.GetString($body) | ConvertFrom-Json)
}

$BreakPath = ''
$BreakLine = 0
$Line = 0
$Program = ''
$Arguments = ''

while ($true) {
    $message = Read-Message
    if ($null -eq $message) { break }
    switch ($message.command) {
        'initialize' { Respond $message @{ supportsConfigurationDoneRequest = $true } }
        'launch' {
            $Program = $message.arguments.program
            $Arguments = (@($message.arguments.args) -join ' ')
            Respond $message $null
            Send-Event 'initialized' @{}
        }
        'setBreakpoints' {
            $lines = @($message.arguments.breakpoints | ForEach-Object { $_.line })
            if ($lines.Count -gt 0) {
                $BreakPath = $message.arguments.source.path
                $BreakLine = [int]$lines[0]
            }
            Respond $message @{ breakpoints = @($lines | ForEach-Object { @{ verified = $true; line = $_ } }) }
        }
        'setExceptionBreakpoints' { Respond $message @{ breakpoints = @() } }
        'configurationDone' {
            Respond $message $null
            Send-Event 'thread' @{ reason = 'started'; threadId = 1 }
            Send-Event 'output' @{ category = 'stdout'; output = "started $Arguments`n" }
            if ($BreakLine -gt 0) {
                $Line = $BreakLine
                Send-Event 'stopped' @{ reason = 'breakpoint'; threadId = 1; allThreadsStopped = $true }
            }
        }
        'stackTrace' {
            Respond $message @{ stackFrames = @(
                @{ id = 1; name = 'main'; source = @{ path = $BreakPath }; line = $Line; column = 1 },
                @{ id = 2; name = 'start'; source = @{ path = $BreakPath }; line = 1; column = 1 }
            ); totalFrames = 2 }
        }
        'scopes' {
            Respond $message @{ scopes = @(
                @{ name = 'Registers'; variablesReference = 9; expensive = $true },
                @{ name = 'Locals'; variablesReference = 7; expensive = $false }
            ) }
        }
        'variables' {
            Respond $message @{ variables = @(@{ name = 'x'; value = "$($Line * 10)"; type = 'int'; variablesReference = 0 }) }
        }
        'next' {
            Respond $message $null
            $Line += 1
            Send-Event 'stopped' @{ reason = 'step'; threadId = 1 }
        }
        'pause' {
            Respond $message $null
            if ($BreakPath -eq '') { $BreakPath = $Program }
            $Line = 3
            Send-Event 'stopped' @{ reason = 'pause'; threadId = $message.arguments.threadId }
        }
        'continue' {
            Respond $message @{ allThreadsContinued = $true }
            Send-Event 'output' @{ category = 'stdout'; output = "done`n" }
            Send-Event 'exited' @{ exitCode = 3 }
            Send-Event 'terminated' @{}
        }
        'disconnect' {
            Respond $message $null
            exit 0
        }
        default { Respond $message $null }
    }
}
