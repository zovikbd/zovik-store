import { createClient } from "npm:@supabase/supabase-js@2.120.0";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL");
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
if (!SUPABASE_URL || !SERVICE_ROLE_KEY) {
  throw new Error("Missing required Supabase Edge Function environment variables");
}

const ALLOWED_ORIGINS = new Set([
  // Dedicated staging Worker only. Production origins are intentionally excluded.
  "https://muddy-haze-5ca6zovik-staging.zovikbd.workers.dev",
]);
const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY, {
  auth: { persistSession: false, autoRefreshToken: false },
});

const json = (status: number, body: Record<string, unknown>, origin: string) =>
  new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "access-control-allow-origin": origin,
      "access-control-allow-headers": "authorization, apikey, content-type, x-client-info",
      "access-control-allow-methods": "POST, OPTIONS",
      "vary": "Origin",
      "cache-control": "no-store",
    },
  });

async function keyedHash(value: string): Promise<string> {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(SERVICE_ROLE_KEY),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const digest = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function cleanText(value: unknown, min: number, max: number): value is string {
  return typeof value === "string" && value.trim().length >= min &&
    value.trim().length <= max && !/[\u0000-\u001f\u007f]/.test(value);
}

Deno.serve(async (req) => {
  const origin = req.headers.get("origin") ?? "";
  if (!ALLOWED_ORIGINS.has(origin)) return new Response("Forbidden", { status: 403 });
  if (req.method === "OPTIONS") {
    return new Response(null, {
      status: 204,
      headers: {
        "access-control-allow-origin": origin,
        "access-control-allow-headers": "authorization, apikey, content-type, x-client-info",
        "access-control-allow-methods": "POST, OPTIONS",
        "vary": "Origin",
      },
    });
  }
  if (req.method !== "POST") return json(405, { error: "Method not allowed" }, origin);
  const contentLength = Number(req.headers.get("content-length") ?? "0");
  if (contentLength > 16_384) return json(413, { error: "Request too large" }, origin);

  let body: Record<string, unknown>;
  try {
    const raw = await req.text();
    if (raw.length > 16_384) return json(413, { error: "Request too large" }, origin);
    body = JSON.parse(raw);
    if (!body || typeof body !== "object" || Array.isArray(body)) throw new Error("bad body");
  } catch {
    return json(400, { error: "Invalid request" }, origin);
  }

  const action = body.action;
  const phone = body.p_phone;
  if ((action !== "checkout" && action !== "review" && action !== "return" && action !== "coupon") ||
      !cleanText(phone, 10, 24) || !/^[+0-9().\s-]+$/.test(phone) ||
      phone.replace(/\D/g, "").length < 10 || phone.replace(/\D/g, "").length > 15) {
    return json(400, { error: "সঠিক তথ্য দিন।" }, origin);
  }

  let rpcName: string;
  let rpcArgs: Record<string, unknown>;
  if (action === "checkout") {
    const { p_customer_name, p_address, p_items, p_delivery_zone, p_coupon_code } = body;
    if (!cleanText(p_customer_name, 2, 100) || !cleanText(p_address, 5, 500) ||
        !Array.isArray(p_items) || p_items.length < 1 || p_items.length > 10 ||
        !["dhaka", "sub_dhaka", "outside_dhaka"].includes(String(p_delivery_zone)) ||
        (p_coupon_code !== undefined && p_coupon_code !== null && p_coupon_code !== "" && !cleanText(p_coupon_code, 3, 30))) {
      return json(400, { error: "অর্ডারের তথ্য সঠিক নয়।" }, origin);
    }
    for (const item of p_items) {
      if (!item || typeof item !== "object" || Array.isArray(item) ||
          typeof item.product_id !== "string" ||
          !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(item.product_id) ||
          !cleanText(item.size, 1, 30) ||
          !Number.isInteger(item.quantity) || item.quantity < 1 || item.quantity > 10) {
        return json(400, { error: "কার্টের তথ্য সঠিক নয়।" }, origin);
      }
    }
    rpcName = "place_cart_order";
    rpcArgs = {
      p_customer_name: p_customer_name.trim(),
      p_phone: phone.trim(),
      p_address: p_address.trim(),
      p_items,
      p_delivery_zone,
      p_coupon_code: typeof p_coupon_code === "string" ? p_coupon_code.trim().toUpperCase() : null,
    };
  } else if (action === "coupon") {
    const { p_code, p_subtotal } = body;
    if (!cleanText(p_code, 3, 30) || !/^[A-Za-z0-9_-]+$/.test(p_code) || typeof p_subtotal !== "number" || !Number.isFinite(p_subtotal) || p_subtotal <= 0 || p_subtotal > 10000000) return json(400, { error: "কুপনের তথ্য সঠিক নয়।" }, origin);
    rpcName = "validate_zovik_coupon";
    rpcArgs = { p_code: p_code.trim().toUpperCase(), p_phone: phone.trim(), p_subtotal };
  } else if (action === "coupon") {
    const { p_code, p_subtotal } = body;
    if (!cleanText(p_code,3,30) || !/^[A-Za-z0-9_-]+$/.test(p_code) || typeof p_subtotal !== "number" || !Number.isFinite(p_subtotal) || p_subtotal<=0 || p_subtotal>10000000) return json(400,{error:"কুপনের তথ্য সঠিক নয়।"},origin);
    rpcName="validate_zovik_coupon";rpcArgs={p_code:p_code.trim().toUpperCase(),p_phone:phone.trim(),p_subtotal};
  } else if (action === "review") {
    const { p_order_id, p_rating, p_review } = body;
    if (typeof p_order_id !== "string" ||
        !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(p_order_id) ||
        !Number.isInteger(p_rating) || p_rating < 1 || p_rating > 5 ||
        !cleanText(p_review, 5, 1000)) {
      return json(400, { error: "রিভিউয়ের তথ্য সঠিক নয়।" }, origin);
    }
    rpcName = "submit_customer_review";
    rpcArgs = {
      p_order_id,
      p_phone: phone.trim(),
      p_rating,
      p_review: p_review.trim(),
    };
  } else {
    const { p_order_id, p_reason, p_details = "" } = body;
    if (typeof p_order_id !== "string" ||
        !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(p_order_id) ||
        !["size_exchange", "wrong_item", "defective_item", "other"].includes(p_reason) ||
        !cleanText(p_details, 0, 1000)) {
      return json(400, { error: "ফেরত/এক্সচেঞ্জ অনুরোধের তথ্য সঠিক নয়।" }, origin);
    }
    rpcName = "submit_customer_return_request";
    rpcArgs = {
      p_order_id,
      p_phone: phone.trim(),
      p_reason,
      p_details: p_details.trim(),
    };
  }

  const phoneDigits = phone.replace(/\D/g, "");
  const trustedIp = req.headers.get("cf-connecting-ip");
  const ipHash = await keyedHash("zovik-ip:" + (trustedIp ?? ("no-ip:" + phoneDigits)));
  const phoneHash = await keyedHash("zovik-phone:" + phoneDigits);
  const { data: allowed, error: limitError } = await admin.rpc("consume_zovik_rate_limit", {
    p_ip_hash: ipHash,
    p_phone_hash: phoneHash,
    p_action: action,
  });
  if (limitError) {
    console.error("Rate limit check failed:", limitError.message);
    return json(503, { error: "সাময়িক সমস্যা হচ্ছে। পরে আবার চেষ্টা করুন।" }, origin);
  }
  if (allowed !== true) return json(429, { error: "অনেকবার চেষ্টা হয়েছে। ১০ মিনিট পরে আবার চেষ্টা করুন।" }, origin);

  const { data, error } = await admin.rpc(rpcName, rpcArgs);
  if (error) {
    console.warn("ZOVIK request rejected:", action, error.code);
    const safeMessage = /stock|unavailable|limit|invalid|duplicate|delivered|delivery|already|return|order|phone|request|সঠিক|স্টক|যাচাই|ইতিমধ্যে|ফেরত|এক্সচেঞ্জ/i.test(error.message)
      ? error.message : "তথ্য যাচাই করা যায়নি। আবার চেষ্টা করুন।";
    return json(400, { error: safeMessage }, origin);
  }
  return json(200, data && typeof data === "object"
    ? { success: true, ...(data as Record<string, unknown>) }
    : { success: true, review_id: data }, origin);
});