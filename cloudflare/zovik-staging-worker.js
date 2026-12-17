/**
 * ZOVIK staging-only static frontend proxy.
 * Serves the staging branch from GitHub without touching Production.
 * Deploy only to the dedicated Cloudflare Worker:
 * muddy-haze-5ca6zovik-staging
 */
const SOURCE = "https://raw.githubusercontent.com/zovikbd/zovik-store/a7ceb7a9666e816c1f36308ff24106c8e2678733";

export default {
  async fetch(request) {
    const incoming = new URL(request.url);
    if (request.method !== "GET" && request.method !== "HEAD") {
      return new Response("Method not allowed", { status: 405, headers: { Allow: "GET, HEAD" } });
    }

    const path = incoming.pathname === "/" ? "/index.html" : incoming.pathname;
    // Prevent path traversal and unexpected upstream hosts.
    if (path.includes("..") || path.includes("\\") || path.startsWith("//")) {
      return new Response("Not found", { status: 404 });
    }

    const upstreamUrl = SOURCE + path + incoming.search;
    const upstream = await fetch(upstreamUrl, {
      method: request.method,
      headers: { Accept: request.headers.get("Accept") || "*/*" },
      redirect: "follow",
    });

    const headers = new Headers(upstream.headers);
    headers.set("X-Robots-Tag", "noindex, nofollow");
    headers.set("Cache-Control", "no-store");
    // Do not inherit GitHub Raw sandbox CSP: it can disable storefront JavaScript.
    headers.delete("Content-Security-Policy");
    headers.delete("Content-Security-Policy-Report-Only");

    // GitHub raw serves .html files as text/plain. Set the browser-facing
    // MIME type from the known file extension, not the upstream header.
    const isHtml = path === "/index.html" || path.endsWith(".html");
    if (!isHtml) {
      return new Response(request.method === "HEAD" ? null : upstream.body, {
        status: upstream.status,
        statusText: upstream.statusText,
        headers,
      });
    }

    headers.set("Content-Type", "text/html; charset=utf-8");
    headers.delete("Content-Length");
    if (request.method === "HEAD") {
      return new Response(null, {
        status: upstream.status,
        statusText: upstream.statusText,
        headers,
      });
    }

    let html = await upstream.text();
    html = html
      .replaceAll("https://zovik-store.zovikbd.workers.dev/", incoming.origin + "/")
      .replaceAll("https://zovik-store.zovikbd.workers.dev", incoming.origin);

    // Make staging safety visible before application JavaScript starts.
    if (incoming.searchParams.get("zovik_test") === "1") {
      const banner = '<div id="zovik-staging-test-banner" role="status" style="position:sticky;top:0;z-index:9999;padding:12px;text-align:center;background:#5b4315;color:#fff1c7;font-weight:bold;border-bottom:1px solid #d6b46a">STAGING SAFE TEST MODE — কোনো আসল অর্ডার বা স্টক পরিবর্তন হবে না</div>';
      html = html.replace(/<body([^>]*)>/i, (match) => match + banner);
    }
    if (!/<meta\s+name=["']robots["']/.test(html)) {
      html = html.replace("</head>", '<meta name="robots" content="noindex,nofollow"></head>');
    }
    return new Response(html, { status: upstream.status, headers });
  },
};
