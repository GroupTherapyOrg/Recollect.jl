# CodeBlock.jl: Dark Prism code block and labeled comparison panel with Copy button.

const _RC_COPY_JS = "(function(b){var c=b.closest('[data-codeblock]').querySelector('code');if(!c)return;navigator.clipboard.writeText(c.innerText).then(function(){b.setAttribute('data-copied','');setTimeout(function(){b.removeAttribute('data-copied')},1400)})})(this)"

const _RC_COPY_BTN = """<button type="button" aria-label="Copy code to clipboard" onclick=""" *
    "\"" *
    _RC_COPY_JS *
    "\"" *
    """ class="rc-btn rc-btn-sm rc-copy"><span class="rc-copy-idle">Copy</span><span class="rc-copy-done">Copied</span></button>"""

const _RC_COPY_INLINE_BTN = """<button type="button" aria-label="Copy code to clipboard" onclick=""" *
    "\"" *
    _RC_COPY_JS *
    "\"" *
    """ class="rc-btn rc-btn-sm rc-copy-inline"><span class="rc-copy-idle">Copy</span><span class="rc-copy-done">Copied</span></button>"""

function CodeBlock(
    code::AbstractString;
    lang::AbstractString = "julia",
    id = nothing,
)
    code_el = Code(:class => "language-$(lang)", code)
    pre_el = id === nothing ?
        Pre(:class => "rc-pre", code_el) :
        Pre(:class => "rc-pre", :id => id, code_el)

    return Div(
        Symbol("data-codeblock") => "",
        :class => "relative",
        RawHtml(_RC_COPY_BTN),
        pre_el,
    )
end

function CodePanel(
    title::AbstractString,
    meta::AbstractString,
    code::AbstractString;
    lang::AbstractString = "julia",
)
    return Div(
        Symbol("data-codeblock") => "",
        :class => "rc-code-panel flex flex-col",
        Div(
            :class => "rc-code-panel-head",
            Div(
                :class => "flex items-center gap-2.5 min-w-0",
                Span(:class => "text-[#f1f5f9] truncate", title),
                Span(:class => "text-[#94a3b8] font-normal truncate", meta),
            ),
            RawHtml(_RC_COPY_INLINE_BTN),
        ),
        Div(
            :class => "flex-1",
            Pre(:class => "rc-pre", Code(:class => "language-$(lang)", code)),
        ),
    )
end
