# RowStyle.jl — Unified StructUtils.jl row-lifting style across SQLite.jl & Postgres.jl
#
# Normalizes SQLite (`missing`, `Int64` booleans/enums/timestamps, JSON `String`)
# and PostgreSQL (`missing`, native `Bool`, `DateTime`, `JSONB`) into identical
# concrete Julia `@table` structs.

struct RecollectRowStyle <: StructUtils.StructStyle end

"""Trait returning `true` only for types declared with `@table struct ...`."""
_is_recollect_table(::Type) = false

function _parse_iso_epoch_ms(raw::AbstractString)::Union{Nothing, EpochMs}
    s = strip(String(raw))
    isempty(s) && return nothing
    tz_offset_ms = Int64(0)
    if endswith(s, 'Z') || endswith(s, 'z')
        s = s[1:prevind(s, lastindex(s))]
    else
        m_tz = match(r"^(.+?)([+-])(\d{2}):?(\d{2})$", s)
        if m_tz !== nothing && occursin(r"[T ]", m_tz.captures[1])
            s = String(m_tz.captures[1])
            sign = m_tz.captures[2] == "-" ? Int64(-1) : Int64(1)
            hh = parse(Int64, m_tz.captures[3])
            mm = parse(Int64, m_tz.captures[4])
            tz_offset_ms = sign * (hh * 3600 + mm * 60) * Int64(1000)
        end
    end
    s = replace(s, ' ' => 'T')
    # Normalize fractional seconds to 3-digit milliseconds if Postgres emitted microseconds
    m_frac = match(r"^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})\.(\d+)$", s)
    if m_frac !== nothing
        frac = rpad(m_frac.captures[2], 3, '0')[1:3]
        s = string(m_frac.captures[1], ".", frac)
    end
    dt = try
        Dates.DateTime(s, Dates.ISODateTimeFormat)
    catch
        return nothing
    end
    return EpochMs(EpochMs(dt).ms - tz_offset_ms)
end

# Convert raw driver cell values into target Julia field type `T`.
function lift_value(::Type{T}, val) where {T}
    if val === nothing || val === missing
        if Nothing <: T
            return nothing
        end
        throw(RecollectError(:null_violation, "Unexpected NULL/missing for non-nullable type $T"; status = 400))
    end
    if Nothing <: T
        inner = Base.nonnothingtype(T)
        return lift_value(inner, val)
    end
    if T === Bool
        val isa Bool && return val
        if val isa Integer
            val == 0 && return false
            val == 1 && return true
            throw(RecollectError(:type_mismatch, "Cannot lift integer $val to Bool (expected 0 or 1)"; status = 400))
        end
        if val isa AbstractString
            lv = lowercase(strip(val))
            lv in ("true", "1", "t") && return true
            lv in ("false", "0", "f") && return false
            throw(RecollectError(:type_mismatch, "Cannot lift string \"$val\" to Bool"; status = 400))
        end
        throw(RecollectError(:type_mismatch, "Cannot lift $(typeof(val)) to Bool"; status = 400))
    elseif T === Int32
        try
            return Int32(val isa AbstractString ? parse(Int32, strip(val)) : val)
        catch
            throw(RecollectError(:type_mismatch, "Cannot lift $(typeof(val)) to Int32"; status = 400))
        end
    elseif T === Int64
        try
            return Int64(val isa AbstractString ? parse(Int64, strip(val)) : val)
        catch
            throw(RecollectError(:type_mismatch, "Cannot lift $(typeof(val)) to Int64"; status = 400))
        end
    elseif T === Float64
        f = try
            Float64(val isa AbstractString ? parse(Float64, strip(val)) : val)
        catch
            throw(RecollectError(:type_mismatch, "Cannot lift $(typeof(val)) to Float64"; status = 400))
        end
        return check_finite(f)
    elseif T === String
        val isa AbstractString || throw(RecollectError(:type_mismatch, "Cannot lift $(typeof(val)) to String"; status = 400))
        return String(val)
    elseif T === EpochMs
        val isa EpochMs && return val
        val isa Integer && return EpochMs(Int64(val))
        val isa Dates.DateTime && return EpochMs(val)
        val isa Dates.TimeType && return EpochMs(Dates.DateTime(val))
        if val isa AbstractString
            s = strip(val)
            if occursin(r"^-?[0-9]{1,19}$", s)
                return EpochMs(parse(Int64, s))
            end
            parsed_dt = _parse_iso_epoch_ms(s)
            parsed_dt !== nothing && return parsed_dt
            throw(RecollectError(:type_mismatch, "Cannot lift string \"$val\" to EpochMs"; status = 400))
        end
        throw(RecollectError(:type_mismatch, "Cannot lift $(typeof(val)) to EpochMs"; status = 400))
    elseif T <: Id
        val isa T && return val
        val isa AbstractString || throw(RecollectError(:type_mismatch, "Cannot lift $(typeof(val)) to $T"; status = 400))
        try
            return T(String(val))
        catch e
            throw(RecollectError(:type_mismatch, sprint(showerror, e); status = 400))
        end
    elseif T <: Enum
        val isa T && return val
        try
            return T(Int32(val isa AbstractString ? parse(Int32, strip(val)) : val))
        catch
            throw(RecollectError(:type_mismatch, "Cannot lift $(repr(val)) to enum $T"; status = 400))
        end
    elseif T <: JSONValue
        val isa T && return val
        inner = T.parameters[1]
        try
            parsed = if val isa AbstractString
                JSON.parse(val)
            elseif val isa JSON.LazyValue
                JSON.parse(val)
            elseif val isa JSON.JSONText
                JSON.parse(val.value)
            else
                val
            end
            if inner === Any
                return T(parsed)
            elseif inner === String && parsed isa AbstractString
                return T(String(parsed))
            end
            return T(StructUtils.make(inner, parsed, RecollectRowStyle()))
        catch e
            throw(RecollectError(:type_mismatch, "Cannot lift value to $T: $(sprint(showerror, e))"; status = 400))
        end
    elseif T === Vector{UInt8}
        val isa Vector{UInt8} && return val
        val isa AbstractVector{UInt8} && return Vector{UInt8}(val)
        if val isa AbstractVector
            out = Vector{UInt8}(undef, length(val))
            for i in eachindex(val)
                el = val[i]
                (el isa Integer && 0 <= el <= 255) || throw(RecollectError(:type_mismatch, "Cannot lift vector element $(repr(el)) to UInt8"; status = 400))
                out[i] = UInt8(el)
            end
            return out
        end
        if val isa AbstractString
            try
                return Base64.base64decode(val)
            catch
                throw(RecollectError(:type_mismatch, "Invalid Base64 for Vector{UInt8}"; status = 400))
            end
        end
        throw(RecollectError(:type_mismatch, "Cannot lift $(typeof(val)) to Vector{UInt8}"; status = 400))
    else
        return StructUtils.make(T, val, RecollectRowStyle())
    end
end

"""
    lift_row(::Type{T}, row) -> T

Materialize a DB row (`NamedTuple`, `AbstractDict`, or `Tables.AbstractRow`)
into concrete `@table struct T` using `RecollectRowStyle`.
"""
function lift_row(::Type{T}, row)::T where {T}
    fnames = fieldnames(T)
    ftypes = fieldtypes(T)
    args = Vector{Any}(undef, length(fnames))
    if row isa AbstractDict
        for i in eachindex(fnames)
            fn = fnames[i]
            raw = if haskey(row, fn)
                row[fn]
            elseif haskey(row, String(fn))
                row[String(fn)]
            else
                missing
            end
            args[i] = lift_value(ftypes[i], raw)
        end
    else
        for i in eachindex(fnames)
            fn = fnames[i]
            args[i] = lift_value(ftypes[i], getproperty(row, fn))
        end
    end
    return T(args...)
end

"""
    lower_value(val, dialect::Symbol)

Lower a typed Julia value into a dialect-safe bind parameter (`:sqlite`, `:postgres`, `:wire`).
"""
function lower_value(val, dialect::Symbol = :sqlite)
    val === nothing && return nothing
    if val isa SecretValue || val isa Base.SecretBuffer
        throw(RecollectError(:secret_leak_forbidden, "Refused to persist a secret value into a database column"; status = 400))
    end
    if val isa Id
        return val.val
    elseif val isa EpochMs
        return dialect === :postgres ? Dates.DateTime(val) : val.ms
    elseif val isa Bool
        return dialect === :sqlite ? (val ? Int64(1) : Int64(0)) : val
    elseif val isa Enum
        return Int32(val)
    elseif val isa Int32
        return dialect === :sqlite ? Int64(val) : val
    elseif val isa Int64
        return dialect === :wire ? string(val) : val
    elseif val isa AbstractFloat
        return check_finite(val)
    elseif val isa JSONValue
        return JSON.json(val.value)
    elseif val isa String
        return val
    elseif val isa Vector{UInt8}
        return dialect === :wire ? Base64.base64encode(val) : val
    else
        return val
    end
end

"""
    row_to_wire(row::T) -> Dict{String, Any}

Serialize a `@table` struct to canonical Recollect wire JSON (with lossless string
encoding for `Int64`, integer encoding for `EpochMs`/`Enum`, and `Id` string).
"""
function row_to_wire(row::T)::Dict{String, Any} where {T}
    d = Dict{String, Any}()
    for fn in fieldnames(T)
        v = getfield(row, fn)
        d[String(fn)] = if v === nothing
            nothing
        elseif v isa Id
            v.val
        elseif v isa EpochMs
            v.ms
        elseif v isa Enum
            Int32(v)
        elseif v isa Int64
            string(v)
        elseif v isa JSONValue
            v.value
        elseif v isa Vector{UInt8}
            Base64.base64encode(v)
        else
            v
        end
    end
    return d
end

"""
    row_to_changelog_dict(td, row) -> Dict{String, Any}

Serialize a storage row dict into canonical, backend-neutral JSON for `_recollect_changelog`:
`EpochMs`/`DateTime` -> `Int64` UTC ms, `Vector{UInt8}` -> Base64 `String`,
`JSONValue`/`JSON.LazyValue` -> JSON text `String`, `Bool` -> `Bool`.
"""
function row_to_changelog_dict(td, row::AbstractDict)::Dict{String, Any}
    out = Dict{String, Any}()
    for col in td.columns
        cname = String(col.name)
        v = Base.get(row, cname, nothing)
        if v === nothing || v === missing
            out[cname] = nothing
        elseif col.type_tag == "epoch_ms"
            out[cname] = lift_value(EpochMs, v).ms
        elseif col.type_tag == "bytes"
            out[cname] = Base64.base64encode(lift_value(Vector{UInt8}, v))
        elseif col.type_tag == "json"
            if v isa AbstractString
                out[cname] = String(v)
            elseif v isa JSON.LazyValue
                out[cname] = JSON.parse(v, JSON.JSONText).value
            elseif v isa JSON.JSONText
                out[cname] = v.value
            elseif v isa JSONValue
                out[cname] = JSON.json(v.value)
            else
                out[cname] = JSON.json(v)
            end
        elseif col.type_tag == "bool"
            out[cname] = lift_value(Bool, v)
        elseif col.type_tag == "i32" || col.type_tag == "enum"
            out[cname] = Int32(lift_value(Int32, v))
        elseif col.type_tag == "i64"
            out[cname] = Int64(lift_value(Int64, v))
        elseif col.type_tag == "f64"
            out[cname] = check_finite(lift_value(Float64, v), col.name)
        else
            out[cname] = String(v)
        end
    end
    return out
end

"""
    changelog_dict_to_row(td, raw, dialect) -> Dict{String, Any}

Restore a parsed `_recollect_changelog` JSON dict into exact `dialect` storage types
(`DateTime` for `:postgres` `epoch_ms`, `Int64` for `:sqlite` `epoch_ms`, `Vector{UInt8}` for `bytes`).
"""
function changelog_dict_to_row(td, raw::AbstractDict, dialect::Symbol = :sqlite)::Dict{String, Any}
    out = Dict{String, Any}()
    for col in td.columns
        cname = String(col.name)
        v = Base.get(raw, cname, nothing)
        if v === nothing || v === missing
            out[cname] = nothing
        elseif col.type_tag == "epoch_ms"
            em = lift_value(EpochMs, v)
            out[cname] = lower_value(em, dialect)
        elseif col.type_tag == "bytes"
            out[cname] = lift_value(Vector{UInt8}, v)
        elseif col.type_tag == "json"
            if v isa AbstractString
                out[cname] = String(v)
            elseif v isa JSON.LazyValue
                out[cname] = JSON.parse(v, JSON.JSONText).value
            elseif v isa JSON.JSONText
                out[cname] = v.value
            else
                out[cname] = JSON.json(v)
            end
        elseif col.type_tag == "bool"
            b = lift_value(Bool, v)
            out[cname] = lower_value(b, dialect)
        elseif col.type_tag == "i32" || col.type_tag == "enum"
            i = lift_value(Int32, v)
            out[cname] = dialect === :sqlite ? Int64(i) : i
        elseif col.type_tag == "i64"
            out[cname] = lift_value(Int64, v)
        elseif col.type_tag == "f64"
            out[cname] = check_finite(lift_value(Float64, v), col.name)
        else
            out[cname] = String(v)
        end
    end
    return out
end
