# DarkModeToggle.jl: module-level dark-mode signal synced with <html>.dark and localStorage.

const dark_mode = create_signal(0)

@island hydrate = :eager function DarkModeToggle()
    is_dark, set_dark = dark_mode

    js("if(document.documentElement.classList.contains('dark'))\$1(1)", set_dark)

    return Button(
        :type => "button",
        Symbol("aria-label") => "Toggle color theme",
        :on_click =>
            () -> begin
                set_dark(1 - is_dark())
                js("document.documentElement.classList.toggle('dark')")
                js("var bp = document.documentElement.getAttribute('data-base-path') || ''")
                js("var sk = bp ? 'therapy-theme:' + bp : 'therapy-theme'")
                js(
                    "localStorage.setItem(sk, document.documentElement.classList.contains('dark') ? 'dark' : 'light')",
                )
            end,
        :class => "rc-icon-btn cursor-pointer",
        RawHtml(
            """<svg class="w-[18px] h-[18px] dark:hidden" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z"/></svg><svg class="w-[18px] h-[18px] hidden dark:block" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="5"/><line x1="12" y1="1" x2="12" y2="3"/><line x1="12" y1="21" x2="12" y2="23"/><line x1="4.22" y1="4.22" x2="5.64" y2="5.64"/><line x1="18.36" y1="18.36" x2="19.78" y2="19.78"/><line x1="1" y1="12" x2="3" y2="12"/><line x1="21" y1="12" x2="23" y2="12"/><line x1="4.22" y1="19.78" x2="5.64" y2="18.36"/><line x1="18.36" y1="5.64" x2="19.78" y2="4.22"/></svg>""",
        ),
    )
end
