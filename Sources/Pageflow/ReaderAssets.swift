import Foundation

/// 본문 웹뷰에 넣는 스타일과 스크립트. 스크립트는 문서와 분리된 월드에서만 돈다.
enum ReaderAssets {
    @MainActor
    static func css(_ s: AppSettings, theme: ReaderTheme) -> String {
        func hex(_ v: UInt32) -> String { String(format: "#%06X", v) }
        let marks: [(String, String)] = theme.isDark
            ? [("ochre", "rgba(217,164,65,.42)"), ("rose", "rgba(214,88,98,.45)"), ("moss", "rgba(125,160,82,.45)"), ("indigo", "rgba(86,128,196,.5)")]
            : [("ochre", "rgba(242,193,78,.55)"), ("rose", "rgba(240,154,154,.55)"), ("moss", "rgba(169,199,127,.6)"), ("indigo", "rgba(147,180,224,.6)")]
        return """
        @layer base {
          #pf > :first-child { margin-top:0; }
          h1,h2,h3,h4,h5,h6 { line-height:1.35; margin:1.6em 0 .7em; font-weight:700; }
          h1 { font-size:1.75em; margin-top:.2em; margin-bottom:1.1em; } h2 { font-size:1.42em; } h3 { font-size:1.18em; }
          h4,h5,h6 { font-size:1em; }
          p { margin:0 0 .9em; } ul,ol { margin:0 0 .9em; padding-left:1.5em; } li { margin:.25em 0; } li p { margin:0; }
          blockquote { margin:1.2em 0; padding-left:1.2em; border-left:2px solid color-mix(in srgb, currentColor 28%, transparent); font-style:normal; opacity:.86; }
          hr { border:0; margin:2em auto; text-align:center; } hr::before { content:"⁂"; opacity:.45; }
          pre { padding:.9em 1em; background:color-mix(in srgb, currentColor 7%, transparent); border-radius:6px; font-size:.84em; line-height:1.55; }
          code { font-size:.88em; } pre code { font-size:1em; }
          table { border-collapse:collapse; margin:1.2em 0; font-size:.9em; line-height:1.5; }
          td,th { border-bottom:1px solid color-mix(in srgb, currentColor 18%, transparent); padding:.45em .8em .45em 0; text-align:left; vertical-align:top; }
          td p { margin:0; } .pf-note { font-size:.86em; opacity:.85; }
        }
        html { background:\(hex(theme.background)); color:\(hex(theme.text)); font-size:\(s.fontSize)px; -webkit-text-size-adjust:none; }
        body { margin:0; height:100vh; overflow:hidden; background:transparent; }
        #pf, #pf p, #pf li, #pf blockquote, #pf td, #pf h1, #pf h2, #pf h3, #pf h4, #pf h5, #pf h6, #pf div, #pf span, #pf a, #pf em, #pf strong, #pf section {
          font-family:\(ReaderFont.find(s.fontID).css); color:inherit; background-color:transparent; }
        #pf pre, #pf code { font-family:ui-monospace, Menlo, monospace; }
        #pf { box-sizing:border-box; font-size:1rem; line-height:\(s.lineHeight); word-break:keep-all; overflow-wrap:anywhere;
              hyphens:auto; -webkit-hyphens:auto; margin:0; }
        #pf p, #pf li { line-height:\(s.lineHeight); \(s.justify ? "text-align:justify;" : "") }
        #pf a[href] { color:\(hex(theme.link)); text-decoration-thickness:1px; text-underline-offset:.18em; }
        #pf img, #pf svg, #pf video { max-width:100%; max-height:calc(100vh - 150px); object-fit:contain; break-inside:avoid; height:auto; }
        #pf pre { white-space:pre-wrap; } #pf table { max-width:100%; }
        #pf h1,#pf h2,#pf h3 { break-inside:avoid; }
        /* WebKit은 다단에서 break-after를 지키지 않는다. 보이지 않는 자리를 함께 잡아 제목이 면 끝에 홀로 남지 않게 한다. */
        body.paged #pf :is(h1,h2,h3)::after { content:""; display:block; height:4.5rem; margin-bottom:-4.5rem; pointer-events:none; } #pf tr { break-inside:avoid; }
        #pf p { orphans:2; widows:2; }
        body.paged #pf { height:100vh; padding:var(--top) var(--m) var(--bottom); column-gap:calc(var(--m) * 2); column-width:var(--col); column-fill:auto; will-change:transform; }
        body.paged.turning #pf { transition:transform .32s cubic-bezier(.3,.7,.2,1); }
        body.scroll { overflow-y:auto; } body.scroll #pf { max-width:calc(38em + var(--m)); margin:0 auto; padding:var(--top) calc(var(--m) / 2) 20vh; }
        ::selection { background:\(theme.isDark ? "rgba(228,128,138,.38)" : "rgba(163,48,63,.20)"); }
        \(marks.map { "::highlight(pf-\($0.0)) { background-color:\($0.1); }" }.joined(separator: "\n"))
        ::highlight(pf-find) { background-color:\(theme.isDark ? "#E4808A" : "#A3303F"); color:#fff; }
        @media (prefers-reduced-motion: reduce) { body.paged.turning #pf { transition:none; } }
        """
    }

    static let script = #"""
    (() => {
      const post = (m) => webkit.messageHandlers.pf.postMessage(m);
      const root = document.getElementById('pf');
      if (!root) return;
      let mode = 'paged', prefs = { margin: 64, columns: 'auto' };
      let V = innerWidth, page = 0, pages = 1, keep = 0, marks = [], nodes = [], total = 0, heads = [];

      const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
      while (walker.nextNode()) { nodes.push({ n: walker.currentNode, s: total }); total += walker.currentNode.data.length; }

      function locate(off) {
        if (!nodes.length) return null;
        off = Math.max(0, Math.min(off, total));
        let lo = 0, hi = nodes.length - 1;
        while (lo < hi) { const mid = (lo + hi + 1) >> 1; if (nodes[mid].s <= off) lo = mid; else hi = mid - 1; }
        return [nodes[lo].n, Math.min(off - nodes[lo].s, nodes[lo].n.data.length)];
      }
      function range(a, b) {
        const p = locate(a), q = locate(b);
        if (!p) return null;
        const r = document.createRange();
        r.setStart(p[0], p[1]); r.setEnd(q[0], q[1]);
        return r;
      }
      function offsetOf(node, o) {
        const r = document.createRange();
        r.setStart(root, 0); r.setEnd(node, o);
        return r.toString().length;
      }
      // 넘기는 중에도 흔들리지 않도록 본문 왼쪽 끝을 기준으로 잰다.
      function boxAt(off) {
        const r = range(off, Math.min(off + 1, total));
        if (!r) return null;
        let b = r.getClientRects()[0];
        if (!b) { const e = r.startContainer.parentElement; b = e && e.getClientRects()[0]; }
        if (!b) return null;
        const o = root.getBoundingClientRect();
        return { x: b.left - o.left, y: b.top - o.top, r: b.right - o.left, b: b.bottom - o.top };
      }
      // 지금 쪽에서 처음 보이는 글자
      function firstVisible() {
        const o = root.getBoundingClientRect();
        const past = (rect) => mode === 'paged' ? rect.right - o.left > page * V + 1 : rect.bottom > 70;
        let lo = 0, hi = nodes.length - 1, found = -1;
        const rectOf = (i, a, b) => { const r = document.createRange(); r.setStart(nodes[i].n, a); r.setEnd(nodes[i].n, b); const l = r.getClientRects(); return l.length ? l[l.length - 1] : null; };
        while (lo <= hi) {
          let mid = (lo + hi) >> 1, probe = mid, rect = null;
          while (probe <= hi && !(rect = rectOf(probe, 0, nodes[probe].n.data.length))) probe++;
          if (!rect) { hi = mid - 1; continue; }
          if (past(rect)) { found = probe; hi = mid - 1; } else lo = probe + 1;
        }
        if (found < 0) return total;
        const len = nodes[found].n.data.length;
        let a = 0, b = len - 1;
        while (a < b) { const m = (a + b) >> 1; const rect = rectOf(found, m, m + 1); if (rect && past(rect)) b = m; else a = m + 1; }
        return nodes[found].s + a;
      }
      function report() {
        let at = '';
        for (const h of heads) if (h.at <= keep) at = h.id;
        post({ type: 'pos', page, pages, offset: keep, total, anchor: at || (heads[0] ? heads[0].id : '') });
      }

      function layout() {
        V = innerWidth;
        const st = document.documentElement.style;
        document.body.classList.toggle('paged', mode === 'paged');
        document.body.classList.toggle('scroll', mode === 'scroll');
        document.body.classList.remove('turning');
        const m = Math.min(prefs.margin, V * 0.12);
        st.setProperty('--m', m + 'px'); st.setProperty('--top', '64px'); st.setProperty('--bottom', '64px');
        if (mode === 'paged') {
          const n = prefs.columns === 'auto' && V >= 980 ? 2 : 1;
          // 한 쪽만 볼 때 줄이 지나치게 길어지지 않게 여백을 넓힌다.
          const cap = 44 * parseFloat(getComputedStyle(document.documentElement).fontSize);
          const mm = Math.max(m, (V / n - cap) / 2);
          st.setProperty('--m', mm + 'px'); st.setProperty('--col', (V - n * 2 * mm) / n + 'px');
          pages = Math.max(1, Math.ceil((root.scrollWidth - mm - 1) / V));
        } else { root.style.transform = ''; pages = 1; }
      }
      function show(p, animate) {
        page = Math.max(0, Math.min(p, pages - 1));
        document.body.classList.toggle('turning', !!animate);
        root.style.transform = `translateX(${-page * V}px)`;
      }
      function reveal(off, animate) {
        const b = boxAt(off);
        if (mode === 'paged') show(b ? Math.floor(b.x / V + 0.001) : 0, animate);
        else scrollTo({ top: b ? Math.max(0, b.y - 80) : 0, behavior: animate ? 'smooth' : 'auto' });
        keep = off;
      }
      function find(query, ordinal) {
        const text = nodes.map((x) => x.n.data).join('').toLowerCase(), q = query.toLowerCase();
        let at = -1;
        for (let i = 0; i <= ordinal; i++) { const next = text.indexOf(q, at + 1); if (next < 0) break; at = next; }
        return at;
      }

      const pf = {
        configure(p, target) {
          heads = (p.anchors || []).map((id) => [id, document.getElementById(id)]).filter((x) => x[1]).map(([id, e]) => ({ id, at: offsetOf(e, 0) }));
          prefs = p; mode = p.columns === 'scroll' ? 'scroll' : 'paged';
          const at = keep; layout();
          if (target) pf.go(target, false); else { reveal(at, false); report(); }
        },
        go(t, animate) {
          let off = 0;
          CSS.highlights.delete('pf-find');
          if (t.kind === 'end') off = Math.max(0, total - 1);
          else if (t.kind === 'offset') off = t.value;
          else if (t.kind === 'fraction') off = Math.floor(total * t.value);
          else if (t.kind === 'anchor') {
            const e = document.getElementById(t.value) || document.getElementsByName(t.value)[0];
            if (e) off = offsetOf(e, 0);
          } else if (t.kind === 'match') {
            const at = find(t.value, t.ordinal);
            if (at >= 0) { off = at; CSS.highlights.set('pf-find', new Highlight(range(at, at + t.value.length))); setTimeout(() => CSS.highlights.delete('pf-find'), 2600); }
          }
          reveal(off, animate);
          if (t.kind === 'end' && mode === 'paged') show(pages - 1, false);
          if (t.kind === 'end') keep = mode === 'paged' ? firstVisible() : off;
          report();
        },
        turn(d) {
          if (mode === 'scroll') {
            const end = scrollY + innerHeight >= document.documentElement.scrollHeight - 4;
            if ((d > 0 && end) || (d < 0 && scrollY <= 0)) return post({ type: 'edge', direction: d });
            return scrollBy({ top: d * innerHeight * 0.88, behavior: 'smooth' });
          }
          const next = page + d;
          if (next < 0 || next >= pages) return post({ type: 'edge', direction: d });
          show(next, true); keep = firstVisibleSettled(); report();
        },
        marks(list) {
          marks = list;
          for (const c of ['ochre', 'rose', 'moss', 'indigo']) {
            const rs = list.filter((m) => m.color === c).map((m) => range(m.start, m.end)).filter(Boolean);
            if (rs.length) CSS.highlights.set('pf-' + c, new Highlight(...rs)); else CSS.highlights.delete('pf-' + c);
          }
        },
        style(css) { document.getElementById('pf-style').textContent = css; },
        clear() { getSelection().removeAllRanges(); },
      };
      // 위치 계산은 본문 기준 좌표라 전환 애니메이션과 무관하다.
      const firstVisibleSettled = firstVisible;
      globalThis.pf = pf;

      // 고르기
      let timer = 0;
      addEventListener('mousedown', () => clearTimeout(timer));
      addEventListener('mouseup', (e) => {
        if (e.button !== 0) return;
        const link = e.target.closest && e.target.closest('a[href]');
        timer = setTimeout(() => {
          const sel = getSelection();
          if (!sel.isCollapsed && sel.rangeCount) {
            const r = sel.getRangeAt(0);
            if (!root.contains(r.commonAncestorContainer)) return;
            const raw = sel.toString(), text = raw.trim();
            if (!text) return;
            let start = offsetOf(r.startContainer, r.startOffset), end = offsetOf(r.endContainer, r.endOffset);
            const inner = r.toString();
            start += inner.length - inner.trimStart().length; end -= inner.length - inner.trimEnd().length;
            send('selection', start, end, text);
          } else if (!link) {
            const c = document.caretRangeFromPoint(e.clientX, e.clientY);
            if (!c || !root.contains(c.startContainer)) return;
            const o = offsetOf(c.startContainer, c.startOffset);
            const hit = marks.find((m) => o >= m.start && o <= m.end);
            if (hit) send('mark', hit.start, hit.end, null, hit.id);
          }
        }, 240);
      });
      function send(type, start, end, text, id) {
        const r = range(start, end);
        if (!r) return;
        const rects = [...r.getClientRects()].filter((b) => b.width > 0 && b.right > 0 && b.left < V && b.bottom > 0 && b.top < innerHeight);
        if (!rects.length) return;
        // 여러 단에 걸쳐 있으면 첫 단만 기준으로 삼는다.
        const first = rects[0], col = rects.filter((b) => Math.abs(b.left - first.left) < V * 0.4 && b.top >= first.top - 2);
        const x = Math.min(...col.map((b) => b.left)), y = Math.min(...col.map((b) => b.top));
        const x2 = Math.max(...col.map((b) => b.right)), y2 = Math.max(...col.map((b) => b.bottom));
        let block = r.startContainer.parentElement;
        while (block && block !== root && !/^(block|list-item|table-cell)$/.test(getComputedStyle(block).display)) block = block.parentElement;
        const near = (block && block !== root ? block : r.startContainer.parentElement);
        const at = start - offsetOf(near, 0);
        post({ type, start, end, text: text ?? r.toString(), id: id ?? '', block: near.textContent, at, rect: [x, y, x2 - x, y2 - y] });
      }

      // 키보드와 트랙패드
      addEventListener('keydown', (e) => {
        if (e.metaKey || e.ctrlKey || e.altKey) return;
        const fwd = ['ArrowRight', 'PageDown', ' '], back = ['ArrowLeft', 'PageUp'];
        if (mode === 'paged') { fwd.push('ArrowDown'); back.push('ArrowUp'); }
        const d = fwd.includes(e.key) ? (e.shiftKey ? (e.key === ' ' ? -1 : 0) : 1) : back.includes(e.key) && !e.shiftKey ? -1 : 0;
        if (d) { e.preventDefault(); pf.turn(d); }
      });
      let acc = 0, quiet = 0, fired = false;
      addEventListener('wheel', (e) => {
        if (mode !== 'paged') return;
        e.preventDefault();
        clearTimeout(quiet); quiet = setTimeout(() => { acc = 0; fired = false; }, 140);
        if (fired) return;
        acc += Math.abs(e.deltaX) > Math.abs(e.deltaY) ? e.deltaX : e.deltaY;
        if (Math.abs(acc) > 45) { fired = true; pf.turn(acc > 0 ? 1 : -1); }
      }, { passive: false });
      let scrollTimer = 0;
      addEventListener('scroll', () => {
        if (mode === 'paged') { if (scrollX || scrollY) scrollTo(0, 0); return; }
        clearTimeout(scrollTimer); scrollTimer = setTimeout(() => { keep = firstVisible(); report(); }, 160);
      });
      let sizing = 0;
      addEventListener('resize', () => { clearTimeout(sizing); sizing = setTimeout(() => { const at = keep; layout(); reveal(at, false); report(); }, 60); });

      const ready = () => post({ type: 'ready' });
      // 글꼴과 그림이 자리를 잡은 뒤에 쪽을 나눈다.
      Promise.race([Promise.all([document.fonts.ready, ...[...document.images].map((i) => i.decode().catch(() => {}))]), new Promise((r) => setTimeout(r, 1500))]).then(ready);
    })();
    """#
}
