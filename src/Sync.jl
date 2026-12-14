# Sync.jl — Ported Convex Sync Protocol (ModifyQuerySet / Transition / Mutation)
#
# Deduplicated reactive subscription broker:
# - Groups identical (query_name, canonical_args, auth_partition) across clients
#   so N viewers watching the same query execute ONCE per invalidation batch.
# - Uses pre_image ∪ post_image interval overlap (`change_overlaps_read_set`) so
#   predicate transitions (`done: false -> true`), transfers, and deletes never leave stale UI.

mutable struct QuerySubscription
    sub_id::String
    client_id::String
    query_name::Symbol
    args::Vector{Any}
    kwargs::Dict{Symbol, Any}
    auth::Union{Nothing, AuthContext}
    read_set::ReadSet
    last_hash::String
    last_ver::Int64
end

mutable struct SyncBroker{B <: AbstractRecollectBackend}
    backend::B
    schema::Schema
    registry::FunctionRegistry
    lock::ReentrantLock
    subs::Dict{String, Dict{String, QuerySubscription}} # client_id -> (sub_id -> sub)
    senders::Dict{String, Function}                     # client_id -> (json_str::String -> Nothing)
    send_locks::Dict{String, ReentrantLock}             # per-client serialization lock
    client_auth::Dict{String, Union{Nothing, AuthContext}}
    last_pushed_ver::Dict{String, Int64}
    coalesce_lock::ReentrantLock
    pending_coalesce_changes::Vector{ChangeRecord}
    pending_coalesce_ver::Int64
    coalesce_timer::Union{Nothing, Timer}
end

function SyncBroker(
    backend::B,
    schema::Schema;
    registry::FunctionRegistry = default_registry(),
) where {B <: AbstractRecollectBackend}
    return SyncBroker{B}(
        backend,
        schema,
        registry,
        ReentrantLock(),
        Dict{String, Dict{String, QuerySubscription}}(),
        Dict{String, Function}(),
        Dict{String, ReentrantLock}(),
        Dict{String, Union{Nothing, AuthContext}}(),
        Dict{String, Int64}(),
        ReentrantLock(),
        ChangeRecord[],
        Int64(0),
        nothing,
    )
end

function register_client!(
    broker::SyncBroker,
    client_id::AbstractString,
    send_fn::Function;
    auth::Union{Nothing, AuthContext} = nothing,
)::Nothing
    lock(broker.lock) do
        cid = String(client_id)
        broker.subs[cid] = Dict{String, QuerySubscription}()
        broker.senders[cid] = send_fn
        broker.send_locks[cid] = ReentrantLock()
        broker.client_auth[cid] = auth
        broker.last_pushed_ver[cid] = Int64(-1)
    end
    return nothing
end

function unregister_client!(broker::SyncBroker, client_id::AbstractString)::Nothing
    lock(broker.lock) do
        cid = String(client_id)
        delete!(broker.subs, cid)
        delete!(broker.senders, cid)
        delete!(broker.send_locks, cid)
        delete!(broker.client_auth, cid)
        delete!(broker.last_pushed_ver, cid)
    end
    return nothing
end

"""Send a serialized frame to `client_id` while holding `broker.send_locks[cid]`."""
function send_to_client!(broker::SyncBroker, client_id::AbstractString, frame::AbstractString)::Bool
    cid = String(client_id)
    sender, slock = lock(broker.lock) do
        (Base.get(broker.senders, cid, nothing), Base.get(broker.send_locks, cid, nothing))
    end
    sender === nothing && return false
    try
        if slock !== nothing
            lock(slock) do
                sender(String(frame))
            end
        else
            sender(String(frame))
        end
        return true
    catch
        return false
    end
end

"""
    revoke_user!(broker, uid; reason = "revoked") -> Int

Invalidate active subscriptions for every connected client matching `uid` and emit
`ReauthRequired` over their WebSocket channel. Returns the number of clients notified.
"""
function revoke_user!(broker::SyncBroker, uid::AbstractString; reason::AbstractString = "revoked")::Int
    target_uid = String(uid)
    cids = String[]
    lock(broker.lock) do
        for (cid, auth) in broker.client_auth
            matched = auth !== nothing && auth.uid == target_uid
            if !matched && haskey(broker.subs, cid)
                matched = any(s -> s.auth !== nothing && s.auth.uid == target_uid, values(broker.subs[cid]))
            end
            if matched
                push!(cids, cid)
                if haskey(broker.subs, cid)
                    empty!(broker.subs[cid])
                end
                broker.client_auth[cid] = nothing
            end
        end
    end
    isempty(cids) && return 0
    frame = JSON.json(Dict{String, Any}(
        "type" => "ReauthRequired",
        "reason" => String(reason),
        "uid" => target_uid,
    ))
    notified = 0
    for cid in cids
        send_to_client!(broker, cid, frame) && (notified += 1)
    end
    return notified
end

function _serialize_query_result(val)
    if val === nothing
        return nothing
    elseif val isa AbstractVector
        return [_serialize_query_result(x) for x in val]
    elseif val isa PageResult
        return Dict{String, Any}(
            "items" => _serialize_query_result(val.items),
            "next_cursor" => val.next_cursor,
            "has_more" => val.has_more,
        )
    elseif _is_recollect_table(typeof(val))
        return row_to_wire(val)
    elseif val isa Id
        return val.val
    elseif val isa EpochMs
        return val.ms
    elseif val isa Enum
        return Int32(val)
    elseif val isa JSONValue
        return val.value
    elseif val isa Vector{UInt8}
        return Base64.base64encode(val)
    elseif val isa AbstractDict
        return Dict{String, Any}(String(k) => _serialize_query_result(v) for (k, v) in val)
    elseif val isa NamedTuple
        return Dict{String, Any}(String(k) => _serialize_query_result(v) for (k, v) in pairs(val))
    else
        return val
    end
end

function _dedup_key(sub::QuerySubscription, fdef::FunctionDef)::String
    # Always partition by authenticated uid, role, and is_owner (even on :public queries)
    # so role transitions or user personalization never leak across sessions.
    auth_part = if sub.auth === nothing
        "__anon__"
    else
        Dict{String, Any}(
            "uid" => sub.auth.uid,
            "role" => String(sub.auth.role),
            "is_owner" => sub.auth.is_owner,
        )
    end
    return bytes2hex(SHA.sha256(_canonical_json(Dict{String, Any}(
        "q" => String(sub.query_name),
        "a" => _serialize_query_result(sub.args),
        "k" => Dict{String, Any}(String(k) => _serialize_query_result(v) for (k, v) in sub.kwargs),
        "p" => auth_part,
    ))))
end

const _RESERVED_CTRL_KWARGS = Set{Symbol}([:auth, :max_rows_read, :max_writes, :max_retries, :max_row_bytes, :registry, :broker])

function _lookup_function_by_name(reg::FunctionRegistry, kind::Symbol, raw_name::AbstractString)::FunctionDef
    dict = kind === :query ? reg.queries : (kind === :mutation ? reg.mutations : reg.actions)
    for (k, fdef) in dict
        String(k) == raw_name && return fdef
    end
    throw(RecollectError(:unknown_function, "Unknown Recollect @$kind `$raw_name`"; status = 404))
end

function _extract_whitelisted_kwargs(fdef::FunctionDef, raw_kwargs)::Dict{Symbol, Any}
    raw_kwargs isa AbstractDict || throw(RecollectError(:invalid_kwargs, "kwargs must be a JSON object"; status = 400))
    isempty(raw_kwargs) && return Dict{Symbol, Any}()
    allowed = Dict{String, Tuple{Symbol, Type}}()
    for i in eachindex(fdef.kwarg_names)
        ksym = fdef.kwarg_names[i]
        ksym in _RESERVED_CTRL_KWARGS && continue
        allowed[String(ksym)] = (ksym, fdef.kwarg_types[i])
    end
    out = Dict{Symbol, Any}()
    for (k, v) in raw_kwargs
        kstr = String(k)
        entry = Base.get(allowed, kstr, nothing)
        entry === nothing && throw(RecollectError(:unknown_kwarg, "Unknown keyword argument `$kstr` for `$(fdef.name)`"; status = 400))
        ksym, T = entry
        out[ksym] = T === Any ? v : lift_value(T, v)
    end
    return out
end

function _coerce_call_args(arg_types::Vector{Type}, raw_args)::Vector{Any}
    raw_args isa AbstractVector || throw(RecollectError(:invalid_args, "args must be a JSON array"; status = 400))
    out = Vector{Any}(undef, length(raw_args))
    for i in eachindex(raw_args)
        T = i <= length(arg_types) ? arg_types[i] : Any
        out[i] = T === Any ? raw_args[i] : lift_value(T, raw_args[i])
    end
    return out
end

function _coerce_call_args(fdef::FunctionDef, raw_args)::Vector{Any}
    raw_args isa AbstractVector || throw(RecollectError(:invalid_args, "args must be a JSON array"; status = 400))
    n = length(raw_args)
    if n < fdef.min_pos_args || n > fdef.max_pos_args
        expected = if fdef.min_pos_args == fdef.max_pos_args
            "$(fdef.min_pos_args)"
        elseif fdef.max_pos_args == typemax(Int)
            "at least $(fdef.min_pos_args)"
        else
            "$(fdef.min_pos_args)..$(fdef.max_pos_args)"
        end
        throw(RecollectError(:invalid_args, "Function `$(fdef.name)` expects $expected positional argument(s), got $n"; status = 400))
    end
    return _coerce_call_args(fdef.arg_types, raw_args)
end

function _coerce_call_kwargs(kw_names::Vector{Symbol}, kw_types::Vector{Type}, raw_kw::Dict{Symbol, Any})::Dict{Symbol, Any}
    tmap = Dict{Symbol, Type}(kw_names[i] => kw_types[i] for i in eachindex(kw_names))
    out = Dict{Symbol, Any}()
    for (k, v) in raw_kw
        T = Base.get(tmap, k, Any)
        out[k] = T === Any ? v : lift_value(T, v)
    end
    return out
end

"""
    handle_sync_message!(broker, client_id, msg; auth) -> Dict{String, Any}

Process a single Convex-grammar WebSocket client frame:
- `ModifyQuerySet`: add/remove active subscriptions and emit initial `Transition`
- `Mutation`: execute OCC mutation, emit `MutationResponse`, and push coalesced `Transition`s
- `Ping`: emit `Pong` heartbeat
"""
function handle_sync_message!(
    broker::SyncBroker,
    client_id::AbstractString,
    msg::AbstractDict;
    auth::Union{Nothing, AuthContext} = nothing,
    dev_mode::Bool = false,
    max_subs_per_client::Int = 64,
    max_sub_args_bytes::Int = 4096,
    max_row_bytes::Int = 32 * 1024,
)::Dict{String, Any}
    mtype = String(Base.get(msg, "type", ""))
    cid = String(client_id)

    if is_auth_expired(auth)
        lock(broker.lock) do
            haskey(broker.subs, cid) && empty!(broker.subs[cid])
            broker.client_auth[cid] = nothing
        end
        return Dict{String, Any}("type" => "ReauthRequired", "reason" => "token_expired")
    end

    lock(broker.lock) do
        if haskey(broker.subs, cid) && auth !== nothing
            broker.client_auth[cid] = auth
        end
    end

    if mtype == "Ping"
        return Dict{String, Any}("type" => "Pong", "ts" => backend_version(broker.backend))
    elseif mtype == "ModifyQuerySet"
        mods = Base.get(msg, "modifications", Any[])
        if !(mods isa AbstractVector) || length(mods) > 32
            return Dict{String, Any}("type" => "Error", "errorCode" => "too_many_modifications", "errorMessage" => "ModifyQuerySet modifications must be an array of at most 32 items")
        end
        updates = Dict{String, Any}[]
        end_ver = backend_version(broker.backend)
        for m in mods
            m isa AbstractDict || continue
            op = String(Base.get(m, "type", ""))
            sid = String(Base.get(m, "queryId", ""))
            if op == "Remove"
                lock(broker.lock) do
                    haskey(broker.subs, cid) && delete!(broker.subs[cid], sid)
                end
                push!(updates, Dict{String, Any}("type" => "QueryRemoved", "queryId" => sid))
            elseif op == "Add"
                raw_qname = String(Base.get(m, "udfPath", ""))
                raw_args = Base.get(m, "args", Any[])
                raw_kwargs = Base.get(m, "kwargs", Dict{String, Any}())
                try
                    if max_sub_args_bytes > 0
                        arg_bytes = ncodeunits(JSON.json(Dict("a" => raw_args, "k" => raw_kwargs)))
                        arg_bytes > max_sub_args_bytes && throw(RecollectError(:sub_args_too_large, "Subscription arguments exceed $(max_sub_args_bytes) bytes"; status = 400))
                    end
                    fdef = _lookup_function_by_name(broker.registry, :query, raw_qname)
                    fdef.auth === :internal && throw(RecollectError(:forbidden, "Internal query `$(fdef.name)` cannot be subscribed externally"; status = 403))
                    coerced_args = _coerce_call_args(fdef, raw_args)
                    coerced_kw = _extract_whitelisted_kwargs(fdef, raw_kwargs)
                    cur_count = lock(broker.lock) do
                        csubs = Base.get(broker.subs, cid, nothing)
                        csubs === nothing ? 0 : (haskey(csubs, sid) ? length(csubs) - 1 : length(csubs))
                    end
                    cur_count >= max_subs_per_client && throw(RecollectError(:too_many_subscriptions, "Exceeded max subscriptions ($max_subs_per_client)"; status = 429))
                    qr = run_query(broker.backend, broker.schema, fdef, coerced_args...; auth = auth, coerced_kw...)
                    wire_val = _serialize_query_result(qr.result)
                    val_hash = bytes2hex(SHA.sha256(_canonical_json(wire_val)))
                    end_ver = max(end_ver, qr.snapshot_ver)
                    sub = QuerySubscription(sid, cid, fdef.name, coerced_args, coerced_kw, auth, qr.read_set, val_hash, qr.snapshot_ver)
                    lock(broker.lock) do
                        csubs = get!(broker.subs, cid) do
                            Dict{String, QuerySubscription}()
                        end
                        csubs[sid] = sub
                    end
                    push!(updates, Dict{String, Any}("type" => "QueryUpdated", "queryId" => sid, "value" => wire_val))
                catch e
                    err_code = e isa RecollectError ? String(e.code) : "internal_error"
                    err_msg = e isa RecollectError ? e.message : (dev_mode ? sprint(showerror, e) : "Internal server error")
                    push!(updates, Dict{String, Any}("type" => "QueryFailed", "queryId" => sid, "errorCode" => err_code, "errorMessage" => err_msg))
                end
            end
        end
        return Dict{String, Any}(
            "type" => "Transition",
            "endVersion" => end_ver,
            "modifications" => updates,
        )

    elseif mtype == "Mutation"
        req_id = Base.get(msg, "requestId", 0)
        raw_mname = String(Base.get(msg, "udfPath", ""))
        raw_args = Base.get(msg, "args", Any[])
        raw_kwargs = Base.get(msg, "kwargs", Dict{String, Any}())
        try
            fdef = _lookup_function_by_name(broker.registry, :mutation, raw_mname)
            fdef.auth === :internal && throw(RecollectError(:forbidden, "Internal mutation `$(fdef.name)` cannot be invoked externally"; status = 403))
            coerced_args = _coerce_call_args(fdef, raw_args)
            coerced_kw = _extract_whitelisted_kwargs(fdef, raw_kwargs)
            mr = run_mutation(broker.backend, broker.schema, fdef, coerced_args...; auth = auth, max_row_bytes = max_row_bytes, coerced_kw...)
            try
                broadcast_changes!(broker, mr.changes, mr.commit_ver)
            catch
            end
            return Dict{String, Any}(
                "type" => "MutationResponse",
                "requestId" => req_id,
                "success" => true,
                "ts" => mr.commit_ver,
                "result" => _serialize_query_result(mr.result),
            )
        catch e
            err_code = e isa RecollectError ? String(e.code) : "internal_error"
            err_msg = e isa RecollectError ? e.message : (dev_mode ? sprint(showerror, e) : "Internal server error")
            return Dict{String, Any}(
                "type" => "MutationResponse",
                "requestId" => req_id,
                "success" => false,
                "errorCode" => err_code,
                "errorMessage" => err_msg,
            )
        end
    else
        return Dict{String, Any}("type" => "Error", "errorCode" => "unknown_message_type", "errorMessage" => "Unsupported type: $mtype")
    end
end

"""
    broadcast_changes!(broker, changes, commit_ver)

Re-evaluate ONLY subscriptions whose `read_set` overlaps `changes` (pre∪post) under a
single consistent backend snapshot, deduplicating identical queries across sockets so
N viewers execute ONCE!
"""
function broadcast_changes!(broker::SyncBroker, changes::Vector{ChangeRecord}, commit_ver::Int64)::Int
    isempty(changes) && return 0
    # Snapshot affected subscriptions (copying immutable query inputs under lock)
    affected = QuerySubscription[]
    lock(broker.lock) do
        for (_, csubs) in broker.subs
            for (_, sub) in csubs
                if any(ch -> change_overlaps_read_set(ch, broker.schema, sub.read_set), changes)
                    push!(affected, sub)
                end
            end
        end
    end
    isempty(affected) && return 0

    # Deduplicate and evaluate ALL unique affected queries under ONE consistent snapshot
    eval_cache = Dict{String, Any}()
    sub_fdefs = Dict{String, FunctionDef}()
    snap_ver = Int64(commit_ver)
    backend_with_snapshot(broker.backend) do sver
        snap_ver = max(snap_ver, sver)
        for sub in affected
            fdef = try
                get_function_def(broker.registry, :query, sub.query_name)
            catch
                continue
            end
            dkey = _dedup_key(sub, fdef)
            sub_fdefs[sub.client_id * "\0" * sub.sub_id] = fdef
            haskey(eval_cache, dkey) && continue
            eval_cache[dkey] = try
                qr = run_query(broker.backend, broker.schema, fdef, sub.args...; auth = sub.auth, sub.kwargs...)
                wire_val = _serialize_query_result(qr.result)
                val_hash = bytes2hex(SHA.sha256(_canonical_json(wire_val)))
                (ok = true, wire_val = wire_val, val_hash = val_hash, read_set = qr.read_set, ver = qr.snapshot_ver)
            catch e
                err_code = e isa RecollectError ? String(e.code) : "query_failed"
                err_msg = e isa RecollectError ? e.message : "Query re-evaluation failed"
                (ok = false, err_code = err_code, err_msg = err_msg)
            end
        end
    end

    # Atomically commit read_set/last_ver/last_hash updates under broker.lock
    per_client = Dict{String, Vector{Dict{String, Any}}}()
    lock(broker.lock) do
        for sub in affected
            csubs = Base.get(broker.subs, sub.client_id, nothing)
            csubs === nothing && continue
            Base.get(csubs, sub.sub_id, nothing) === sub || continue
            fdef = Base.get(sub_fdefs, sub.client_id * "\0" * sub.sub_id, nothing)
            fdef === nothing && continue
            dkey = _dedup_key(sub, fdef)
            cached = Base.get(eval_cache, dkey, nothing)
            cached === nothing && continue
            if !cached.ok
                mods = get!(per_client, sub.client_id) do
                    Dict{String, Any}[]
                end
                push!(mods, Dict{String, Any}("type" => "QueryFailed", "queryId" => sub.sub_id, "errorCode" => cached.err_code, "errorMessage" => cached.err_msg))
                continue
            end
            cached.ver < sub.last_ver && continue
            sub.read_set = cached.read_set
            sub.last_ver = max(sub.last_ver, cached.ver)
            if cached.val_hash != sub.last_hash
                sub.last_hash = cached.val_hash
                mods = get!(per_client, sub.client_id) do
                    Dict{String, Any}[]
                end
                push!(mods, Dict{String, Any}("type" => "QueryUpdated", "queryId" => sub.sub_id, "value" => cached.wire_val))
            end
        end
    end

    pushed = 0
    end_ver = max(commit_ver, snap_ver)
    for (cid, mods) in per_client
        sender, slock = lock(broker.lock) do
            (Base.get(broker.senders, cid, nothing), Base.get(broker.send_locks, cid, nothing))
        end
        sender === nothing && continue
        frame = JSON.json(Dict{String, Any}(
            "type" => "Transition",
            "endVersion" => end_ver,
            "modifications" => mods,
        ))
        try
            if slock !== nothing
                lock(slock) do
                    prev_v = lock(broker.lock) do
                        Base.get(broker.last_pushed_ver, cid, Int64(-1))
                    end
                    if end_ver >= prev_v
                        sender(frame)
                        lock(broker.lock) do
                            haskey(broker.last_pushed_ver, cid) && (broker.last_pushed_ver[cid] = end_ver)
                        end
                        pushed += 1
                    end
                end
            else
                sender(frame)
                pushed += 1
            end
        catch
        end
    end
    return pushed
end

"""
    schedule_broadcast!(broker, changes, commit_ver; coalesce_ms = 0)

Coalesce bursts of rapid changes over `coalesce_ms` milliseconds into one
batched `broadcast_changes!` pass (or execute synchronously when `coalesce_ms <= 0`).
"""
function schedule_broadcast!(
    broker::SyncBroker,
    changes::Vector{ChangeRecord},
    commit_ver::Int64;
    coalesce_ms::Int = 0,
)::Int
    isempty(changes) && return 0
    if coalesce_ms <= 0
        return broadcast_changes!(broker, changes, commit_ver)
    end
    lock(broker.coalesce_lock) do
        append!(broker.pending_coalesce_changes, changes)
        broker.pending_coalesce_ver = max(broker.pending_coalesce_ver, commit_ver)
        if broker.coalesce_timer === nothing
            broker.coalesce_timer = Timer(coalesce_ms / 1000.0) do _t
                batch_changes, batch_ver = lock(broker.coalesce_lock) do
                    c = copy(broker.pending_coalesce_changes)
                    v = broker.pending_coalesce_ver
                    empty!(broker.pending_coalesce_changes)
                    broker.coalesce_timer = nothing
                    (c, v)
                end
                try
                    broadcast_changes!(broker, batch_changes, batch_ver)
                catch
                end
            end
        end
    end
    return 0
end
