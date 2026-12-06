# SyncPlayground.jl: Interactive WasmGC island demonstrating Recollect.jl's
# OCC commit log, ReadSet invalidation across dual subscriptions, and retry counter.

@island hydrate = :eager function SyncPlayground()
    tx_version, set_tx_version = create_signal(Int64(1))
    total_tasks, set_total_tasks = create_signal(Int64(3))
    open_tasks, set_open_tasks = create_signal(Int64(2))
    occ_retries, set_occ_retries = create_signal(Int64(0))
    sub_a_pushes, set_sub_a_pushes = create_signal(Int64(1))
    sub_b_pushes, set_sub_b_pushes = create_signal(Int64(1))

    return Div(
        Symbol("data-sync-playground") => "",
        :class => "rc-card p-5 sm:p-6 space-y-5",
        Div(
            :class => "flex flex-wrap items-center justify-between gap-2 pb-3 border-b border-[var(--hairline)]",
            Div(
                :class => "flex items-center gap-2",
                Span(:class => "inline-block w-2 h-2 rounded-full bg-[#389826]"),
                Span(:class => "font-mono text-xs font-semibold text-[var(--text)]", "Interactive OCC & SyncBroker Model"),
            ),
            Div(
                :class => "flex items-center gap-2",
                Span(:class => "rc-badge rc-badge-accent", "WasmGC Island"),
                Span(
                    :class => "rc-badge",
                    "v",
                    Span(Symbol("data-tx-version") => "", tx_version),
                ),
            ),
        ),
        Div(
            :class => "grid grid-cols-1 sm:grid-cols-2 gap-4",
            Div(
                :class => "p-4 rounded-lg border border-[var(--hairline)] bg-[var(--stage-bg)] space-y-1.5",
                P(:class => "font-mono text-[11px] uppercase tracking-wider rc-muted m-0", "Subscription A: list_tasks(only_open=false)"),
                Div(
                    :class => "flex items-baseline justify-between",
                    P(:class => "text-2xl font-bold text-[var(--text)] m-0", Span(Symbol("data-total-tasks") => "", total_tasks), " rows"),
                    Span(:class => "font-mono text-xs rc-muted", "transitions: ", Span(sub_a_pushes)),
                ),
                P(:class => "text-xs rc-muted m-0", "ReadSet: index(Task, :by_owner)"),
            ),
            Div(
                :class => "p-4 rounded-lg border border-[var(--hairline)] bg-[var(--stage-bg)] space-y-1.5",
                P(:class => "font-mono text-[11px] uppercase tracking-wider rc-muted m-0", "Subscription B: list_tasks(only_open=true)"),
                Div(
                    :class => "flex items-baseline justify-between",
                    P(:class => "text-2xl font-bold text-[var(--accent)] m-0", Span(Symbol("data-open-tasks") => "", open_tasks), " open"),
                    Span(:class => "font-mono text-xs rc-muted", "transitions: ", Span(sub_b_pushes)),
                ),
                P(:class => "text-xs rc-muted m-0", "ReadSet: index(Task, :by_owner_done, (uid, false))"),
            ),
        ),
        Div(
            :class => "flex flex-wrap items-center gap-2.5",
            Button(
                :type => "button",
                Symbol("data-btn-insert") => "",
                :class => "rc-btn rc-btn-primary rc-btn-sm",
                :on_click => () -> begin
                    set_tx_version(tx_version() + Int64(1))
                    set_total_tasks(total_tasks() + Int64(1))
                    set_open_tasks(open_tasks() + Int64(1))
                    set_sub_a_pushes(sub_a_pushes() + Int64(1))
                    set_sub_b_pushes(sub_b_pushes() + Int64(1))
                end,
                "+ insert!(Task)",
            ),
            Button(
                :type => "button",
                Symbol("data-btn-toggle") => "",
                :class => "rc-btn rc-btn-sm",
                :on_click => () -> begin
                    if open_tasks() > Int64(0)
                        set_tx_version(tx_version() + Int64(1))
                        set_open_tasks(open_tasks() - Int64(1))
                        set_sub_a_pushes(sub_a_pushes() + Int64(1))
                        set_sub_b_pushes(sub_b_pushes() + Int64(1))
                    end
                end,
                "patch!(done = true)",
            ),
            Button(
                :type => "button",
                Symbol("data-btn-done-edit") => "",
                :class => "rc-btn rc-btn-sm",
                :on_click => () -> begin
                    if total_tasks() > open_tasks()
                        set_tx_version(tx_version() + Int64(1))
                        set_sub_a_pushes(sub_a_pushes() + Int64(1))
                    end
                end,
                "patch!(closed note)",
            ),
            Button(
                :type => "button",
                Symbol("data-btn-occ") => "",
                :class => "rc-btn rc-btn-sm",
                :on_click => () -> begin
                    set_occ_retries(occ_retries() + Int64(1))
                    set_tx_version(tx_version() + Int64(1))
                    set_sub_a_pushes(sub_a_pushes() + Int64(1))
                end,
                "Simulate OCC retry",
            ),
        ),
        Div(
            :class => "flex flex-wrap items-center justify-between gap-2 text-xs font-mono rc-muted pt-2 border-t border-[var(--hairline)]",
            Span("Notice: patching a closed task invalidates Subscription A only (pre/post-image disjoint from Sub B)."),
            Span("OCC retries committed: ", Span(Symbol("data-occ-retries") => "", occ_retries)),
        ),
    )
end
