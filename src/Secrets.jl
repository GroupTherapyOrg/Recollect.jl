# Secrets.jl - Action-only runtime secrets following Convex's deterministic boundary
#
# Only `@action` functions (via `ActionCtx`) may read runtime secrets from `ENV`.
# Deterministic `@query` and `@mutation` functions cannot access secrets, keeping
# transactions replayable on OCC retries and preventing secrets from leaking to
# subscribed browser clients or database columns.

"""
    SecretValue(name, buf)

Redacted wrapper around Julia's `Base.SecretBuffer`. Always prints as
`SecretValue("<name>: ***")` in logs and stacktraces, cannot be persisted into
database columns via `lower_value`, and cannot be returned over RPC or WebSocket
via `_serialize_query_result`.
"""
struct SecretValue
    name::String
    buf::Base.SecretBuffer
end

SecretValue(name::AbstractString, value::AbstractString) =
    SecretValue(String(name), Base.SecretBuffer(String(value)))

Base.show(io::IO, s::SecretValue) = print(io, "SecretValue(\"", s.name, ": ***\")")
Base.print(io::IO, s::SecretValue) = print(io, "SecretValue(\"", s.name, ": ***\")")
Base.string(s::SecretValue) = "SecretValue(\"$(s.name): ***\")"

is_shredded(s::SecretValue)::Bool = Base.isshredded(s.buf)

function shred!(s::SecretValue)::SecretValue
    Base.shred!(s.buf)
    return s
end

function reveal(s::SecretValue)::String
    Base.isshredded(s.buf) && throw(RecollectError(:secret_shredded, "Secret `$(s.name)` has already been shredded"; status = 500))
    seekstart(s.buf)
    return read(s.buf, String)
end

with_secret(f::Function, s::SecretValue) = f(reveal(s))

"""
    secret(ctx::ActionCtx, name::AbstractString; default=nothing) -> SecretValue

Read a server-only runtime secret from `ENV[name]` inside an `@action` function.
Throws `RecollectError(:missing_secret, ...)` if the variable is unset and no
`default` is provided. Calling `secret` with `QueryCtx` or `MutationCtx` throws
`RecollectError(:secret_forbidden_in_tx, ...)`.
"""
function secret(
    ::ActionCtx,
    name::AbstractString;
    default::Union{Nothing, AbstractString} = nothing,
)::SecretValue
    key = String(name)
    raw = get(ENV, key, nothing)
    if raw === nothing || isempty(raw)
        if default !== nothing
            return SecretValue(key, String(default))
        end
        throw(RecollectError(
            :missing_secret,
            "Required secret environment variable `$(key)` is not set";
            status = 500,
        ))
    end
    return SecretValue(key, raw)
end

function secret(::QueryCtx, name::AbstractString; default = nothing)
    throw(RecollectError(
        :secret_forbidden_in_tx,
        "Cannot access secret `$(name)` inside a @query function. Secrets are only permitted inside @action functions.";
        status = 403,
    ))
end

function secret(::MutationCtx, name::AbstractString; default = nothing)
    throw(RecollectError(
        :secret_forbidden_in_tx,
        "Cannot access secret `$(name)` inside a @mutation function. Secrets are only permitted inside @action functions.";
        status = 403,
    ))
end
