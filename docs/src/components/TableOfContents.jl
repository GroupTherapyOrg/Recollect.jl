# TableOfContents.jl: Straight 2px rail-riding right TOC synced with ClientRouter.

const _RC_TOC_SCROLLSPY_JS = """<script>(function(){
  function createController() {
    var items = [];
    var navEl = null;
    var activeId = null;
    var rafId = null;
    var bound = false;

    function getOffset() {
      var header = document.querySelector('header');
      return (header ? header.getBoundingClientRect().height : 64) + 32;
    }

    function setActive(id) {
      if (id === activeId) return;
      activeId = id;
      for (var i = 0; i < items.length; i++) {
        var on = items[i].id === id;
        items[i].link.classList.toggle('rc-toc-active', on);
        if (on) items[i].link.setAttribute('aria-current', 'location');
        else items[i].link.removeAttribute('aria-current');
      }
    }

    function computeActive() {
      rafId = null;
      if (!items.length) return;
      var offset = getOffset();
      var chosen = items[0].id;
      for (var k = 0; k < items.length; k++) {
        var el = items[k].target;
        if (!el || !el.isConnected) continue;
        if (el.getBoundingClientRect().top <= offset) chosen = items[k].id;
        else break;
      }
      setActive(chosen);
    }

    function schedule() {
      if (rafId !== null) return;
      rafId = window.requestAnimationFrame(computeActive);
    }

    function destroy() {
      if (!bound) return;
      bound = false;
      window.removeEventListener('scroll', schedule);
      window.removeEventListener('resize', schedule);
      if (rafId !== null) { window.cancelAnimationFrame(rafId); rafId = null; }
      items = []; navEl = null; activeId = null;
    }

    function init() {
      destroy();
      navEl = document.querySelector('[data-toc]');
      if (!navEl) return;
      var links = navEl.querySelectorAll('[data-toc-link]');
      items = [];
      for (var i = 0; i < links.length; i++) {
        var id = links[i].getAttribute('data-toc-link');
        var target = id ? document.getElementById(id) : null;
        if (id && target) items.push({ id: id, link: links[i], target: target });
      }
      if (!items.length) return;
      bound = true;
      window.addEventListener('scroll', schedule, { passive: true });
      window.addEventListener('resize', schedule, { passive: true });
      computeActive();
    }

    return { init: init, destroy: destroy };
  }

  if (!window.__rcToc) {
    window.__rcToc = createController();
    window.addEventListener('therapy:router:before-swap', function() { window.__rcToc.destroy(); });
    window.addEventListener('therapy:router:loaded', function() { window.__rcToc.init(); });
  }
  window.__rcToc.init();
})();</script>"""

function TableOfContents(sections::Vector{Tuple{String, String}})
    return Nav(
        Symbol("aria-label") => "On this page",
        Symbol("data-toc") => "",
        :class => "hidden xl:block rc-toc-nav",
        P(
            :class => "text-[11px] font-mono uppercase tracking-wider rc-muted mb-2.5 pl-[0.9rem]",
            "On This Page",
        ),
        Div(
            :class => "rc-toc-list space-y-0.5",
            For(sections) do (id, label)
                A(
                    :href => "#$id",
                    Symbol("data-toc-link") => id,
                    :class => "rc-toc-link",
                    label,
                )
            end,
        ),
        RawHtml(_RC_TOC_SCROLLSPY_JS),
    )
end

function PageWithTOC(sections::Vector{Tuple{String, String}}, content)
    return Div(
        :class => "xl:grid xl:grid-cols-[minmax(0,1fr)_12.5rem] xl:gap-14",
        Div(:class => "min-w-0", content),
        TableOfContents(sections),
    )
end
