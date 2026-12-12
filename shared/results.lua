StashResults = {}

function StashResults.Ok(value)
    return { ok = true, value = value }
end

function StashResults.Err(code, message, details)
    return { ok = false, code = code, message = message, details = details }
end
