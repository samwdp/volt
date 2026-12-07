$ErrorActionPreference = 'Stop'
$InputStream = [Console]::OpenStandardInput()
$OutputStream = [Console]::OpenStandardOutput()
$Utf8 = [System.Text.UTF8Encoding]::new($false)

# ACP over stdio is newline-delimited JSON, like real agents (cursor `agent acp`). A client that
# sends Content-Length headers gets no answer here, as with a real agent.
$Reader = [System.IO.StreamReader]::new($InputStream, $Utf8)
$Banner = $Utf8.GetBytes("fixture agent ready`n")
$OutputStream.Write($Banner, 0, $Banner.Length)
$OutputStream.Flush()

function Send-Message($Value) {
    $json = $Value | ConvertTo-Json -Compress -Depth 10
    $body = $Utf8.GetBytes($json + "`n")
    $OutputStream.Write($body, 0, $body.Length)
    $OutputStream.Flush()
}

function Read-Message {
    while ($true) {
        $line = $Reader.ReadLine()
        if ($null -eq $line) { return $null }
        $line = $line.Trim()
        if ($line.StartsWith('{')) {
            return ($line | ConvertFrom-Json)
        }
    }
}

function Wait-Response($Id) {
    while ($true) {
        $m = Read-Message
        if ($null -eq $m) { return $null }
        if ($null -eq $m.method -and "$($m.id)" -eq "$Id") { return $m }
    }
}

while ($true) {
    $message = Read-Message
    if ($null -eq $message) { break }
    switch ($message.method) {
        'initialize' {
            $reqVer = 1
            if ($null -ne $message.params.protocolVersion) {
                $reqVer = [int]$message.params.protocolVersion
            }
            if ($reqVer -ge 2) {
                # Negotiate v2 with shared capabilities/info (no agentCapabilities).
                Send-Message @{
                    jsonrpc = '2.0'
                    id = $message.id
                    result = @{
                        protocolVersion = 2
                        capabilities = @{ session = @{} }
                        authMethods = @()
                        info = @{ name = 'fixture'; title = 'Fixture'; version = '2' }
                    }
                }
            } else {
                Send-Message @{
                    jsonrpc = '2.0'
                    id = $message.id
                    result = @{
                        protocolVersion = 1
                        agentCapabilities = @{
                            loadSession = $true
                            sessionCapabilities = @{ list = @{} }
                        }
                        authMethods = @()
                        agentInfo = @{ name = 'fixture'; version = '1' }
                    }
                }
            }
        }
        'session/list' {
            $cwd = $message.params.cwd
            Send-Message @{
                jsonrpc = '2.0'
                id = $message.id
                result = @{
                    sessions = @(
                        @{ sessionId = 'root'; title = 'Current root'; cwd = $cwd; updatedAt = '2026-01-01T00:00:00Z' },
                        @{ sessionId = 'saved-1'; title = 'Saved Alpha'; cwd = $cwd; updatedAt = '2026-01-02T00:00:00Z' },
                        @{ sessionId = 'saved-2'; title = 'Saved Beta'; cwd = $cwd }
                    )
                }
            }
        }
        'session/load' {
            $loaded = $message.params.sessionId
            Send-Message @{
                jsonrpc = '2.0'
                method = 'session/update'
                params = @{
                    sessionId = $loaded
                    update = @{
                        sessionUpdate = 'agent_message_chunk'
                        content = @{ type = 'text'; text = "Loaded $loaded" }
                    }
                }
            }
            Send-Message @{
                jsonrpc = '2.0'
                id = $message.id
                result = @{
                    modes = @{
                        currentModeId = 'ask'
                        availableModes = @(@{ id = 'ask'; name = 'Ask' }, @{ id = 'code'; name = 'Code' })
                    }
                    models = @{
                        currentModelId = 'fast'
                        availableModels = @(@{ modelId = 'fast'; name = 'Fast' }, @{ modelId = 'deep'; name = 'Deep' })
                    }
                }
            }
        }
        'session/resume' {
            # ACP v2: resume with optional history replay, then replay_complete + state_update.
            $loaded = $message.params.sessionId
            $replay = $false
            if ($null -ne $message.params.replayFrom -and $null -ne $message.params.replayFrom.type) {
                $replay = $true
            }
            if ($replay) {
                Send-Message @{
                    jsonrpc = '2.0'
                    method = 'session/update'
                    params = @{
                        sessionId = $loaded
                        update = @{
                            sessionUpdate = 'agent_message_chunk'
                            content = @{ type = 'text'; text = "Loaded $loaded" }
                        }
                    }
                }
                Send-Message @{
                    jsonrpc = '2.0'
                    method = 'session/update'
                    params = @{
                        sessionId = $loaded
                        update = @{ sessionUpdate = 'replay_complete' }
                    }
                }
            }
            Send-Message @{
                jsonrpc = '2.0'
                method = 'session/update'
                params = @{
                    sessionId = $loaded
                    update = @{ sessionUpdate = 'state_update'; state = 'idle' }
                }
            }
            Send-Message @{
                jsonrpc = '2.0'
                id = $message.id
                result = @{
                    configOptions = @(
                        @{
                            id = 'model'
                            name = 'Model'
                            category = 'model'
                            type = 'select'
                            currentValue = 'fast'
                            options = @(
                                @{ name = 'Fast'; value = 'fast' },
                                @{ name = 'Deep'; value = 'deep' }
                            )
                        }
                    )
                }
            }
        }
        'session/new' {
            Send-Message @{
                jsonrpc = '2.0'
                id = $message.id
                result = @{
                    sessionId = 'root'
                    modes = @{
                        currentModeId = 'ask'
                        availableModes = @(@{ id = 'ask'; name = 'Ask' }, @{ id = 'code'; name = 'Code' })
                    }
                    models = @{
                        currentModelId = 'fast'
                        availableModels = @(@{ modelId = 'fast'; name = 'Fast' }, @{ modelId = 'deep'; name = 'Deep' })
                    }
                    # Claude ACP style: models also (preferentially) via configOptions select.
                    configOptions = @(
                        @{
                            id = 'model'
                            name = 'Model'
                            category = 'model'
                            type = 'select'
                            currentValue = 'fast'
                            options = @(
                                @{ name = 'Fast'; value = 'fast'; description = 'Quick' },
                                @{ name = 'Deep'; value = 'deep'; description = 'Thorough' },
                                @{ name = 'Default (recommended)'; value = 'default'; description = 'Agent default' }
                            )
                        }
                    )
                }
            }
            Send-Message @{
                jsonrpc = '2.0'
                method = 'session/update'
                params = @{
                    sessionId = 'root'
                    update = @{ sessionUpdate = 'state_update'; state = 'idle' }
                }
            }
            Send-Message @{
                jsonrpc = '2.0'
                method = 'session/update'
                params = @{
                    sessionId = 'root'
                    update = @{
                        sessionUpdate = 'available_commands_update'
                        availableCommands = @(@{ name = 'plan'; description = 'Plan first' }, @{ name = 'review'; description = 'Review the diff' }, @{ name = 'run'; description = 'Run it' })
                    }
                }
            }
            Send-Message @{
                jsonrpc = '2.0'
                method = 'session/update'
                params = @{
                    sessionId = 'root'
                    update = @{
                        sessionUpdate = 'agent_message_chunk'
                        content = @{ type = 'text'; text = 'Fixture root reply' }
                    }
                }
            }
            Send-Message @{
                jsonrpc = '2.0'
                method = 'session/update'
                params = @{
                    sessionId = 'root'
                    update = @{
                        sessionUpdate = 'subagent_update'
                        sessionId = 'child'
                        title = 'Investigator'
                        state = @{ state = 'running' }
                    }
                }
            }
            # Claude-shaped task handoff: session_message into the child fold.
            Send-Message @{
                jsonrpc = '2.0'
                method = 'session/update'
                params = @{
                    sessionId = 'child'
                    update = @{
                        sessionUpdate = 'session_message'
                        messageId = 'msg_task_1'
                        senderSessionId = 'root'
                        recipientSessionId = 'child'
                        content = @(
                            @{ type = 'text'; text = 'Investigate the failure.' }
                        )
                    }
                }
            }
            Send-Message @{
                jsonrpc = '2.0'
                method = 'session/update'
                params = @{
                    sessionId = 'child'
                    update = @{
                        sessionUpdate = 'agent_message_chunk'
                        content = @{ type = 'text'; text = 'Nested fixture reply' }
                    }
                }
            }
            # Finished child: idle collapses the fold (association stays).
            Send-Message @{
                jsonrpc = '2.0'
                method = 'session/update'
                params = @{
                    sessionId = 'child'
                    update = @{
                        sessionUpdate = 'state_update'
                        state = 'idle'
                        stopReason = 'end_turn'
                    }
                }
            }
            Send-Message @{
                jsonrpc = '2.0'
                method = 'session/update'
                params = @{
                    sessionId = 'root'
                    update = @{
                        sessionUpdate = 'subagent_update'
                        sessionId = 'child'
                        state = @{ state = 'idle'; stopReason = 'end_turn' }
                    }
                }
            }
        }
        'session/prompt' {
            $promptId = $message.id
            $path = $message.params.prompt[0].text
            if ($path -eq 'PLAN_TODOS') {
                # Seed Plan, then Cursor-style update_todos request (must be answered).
                Send-Message @{
                    jsonrpc = '2.0'
                    method = 'session/update'
                    params = @{
                        sessionId = 'root'
                        update = @{
                            sessionUpdate = 'plan'
                            entries = @(
                                @{ content = 'Fixture plan A'; status = 'in_progress'; priority = 'high' },
                                @{ content = 'Fixture plan B'; status = 'pending'; priority = 'medium' }
                            )
                        }
                    }
                }
                Send-Message @{
                    jsonrpc = '2.0'
                    id = 910
                    method = 'cursor/update_todos'
                    params = @{
                        toolCallId = 'todo-1'
                        merge = $false
                        todos = @(
                            @{ id = 'a'; content = 'Fixture plan A'; status = 'completed' },
                            @{ id = 'b'; content = 'Fixture plan B'; status = 'completed' }
                        )
                    }
                }
                $null = Wait-Response 910
                Send-Message @{
                    jsonrpc = '2.0'
                    method = 'session/update'
                    params = @{
                        sessionId = 'root'
                        update = @{
                            sessionUpdate = 'agent_message_chunk'
                            content = @{ type = 'text'; text = 'plan todos updated' }
                        }
                    }
                }
                Send-Message @{ jsonrpc = '2.0'; id = $promptId; result = @{ stopReason = 'end_turn' } }
                break
            }
            # Read a file through the client (it must answer with the editor's view of the file).
            Send-Message @{ jsonrpc = '2.0'; id = 'read-1'; method = 'fs/read_text_file'; params = @{ sessionId = 'root'; path = $path } }
            $reply = Wait-Response 'read-1'
            Send-Message @{ jsonrpc = '2.0'; method = 'session/update'; params = @{ sessionId = 'root'; update = @{ sessionUpdate = 'agent_message_chunk'; content = @{ type = 'text'; text = "read: $($reply.result.content)" } } } }
            # Ask permission; the answer is echoed into the transcript.
            Send-Message @{ jsonrpc = '2.0'; method = 'session/update'; params = @{ sessionId = 'root'; update = @{ sessionUpdate = 'tool_call'; toolCallId = 't1'; title = 'Edit file'; kind = 'edit'; status = 'pending'; content = @(@{ type = 'content'; content = @{ type = 'text'; text = 'Editing a.txt' } }, @{ type = 'diff'; path = 'a.txt'; oldText = "old line`nkeep"; newText = "new line`nkeep" }) } } }
            Send-Message @{ jsonrpc = '2.0'; id = 77; method = 'session/request_permission'; params = @{ sessionId = 'root'; toolCall = @{ toolCallId = 't1'; title = 'Edit file' }; options = @(@{ optionId = 'allow'; name = 'Allow'; kind = 'allow_once' }, @{ optionId = 'reject'; name = 'Reject'; kind = 'reject_once' }) } }
            $answer = Wait-Response 77
            $choice = if ($answer.result.outcome.outcome -eq 'selected') { $answer.result.outcome.optionId } else { 'cancelled' }
            Send-Message @{ jsonrpc = '2.0'; method = 'session/update'; params = @{ sessionId = 'root'; update = @{ sessionUpdate = 'tool_call_update'; toolCallId = 't1'; status = 'completed' } } }
            Send-Message @{ jsonrpc = '2.0'; method = 'session/update'; params = @{ sessionId = 'root'; update = @{ sessionUpdate = 'agent_message_chunk'; content = @{ type = 'text'; text = " permission: $choice" } } } }
            # v2 clients treat prompt result as ack; idle state_update ends the turn.
            Send-Message @{ jsonrpc = '2.0'; method = 'session/update'; params = @{ sessionId = 'root'; update = @{ sessionUpdate = 'state_update'; state = 'idle'; stopReason = 'end_turn' } } }
            Send-Message @{ jsonrpc = '2.0'; id = $promptId; result = @{ stopReason = 'end_turn' } }
        }
        'session/set_config_option' {
            # Accept v1 ({value}) and v2 ({type,value}) shapes.
            Send-Message @{ jsonrpc = '2.0'; id = $message.id; result = @{ configOptions = @() } }
        }
    }
}
