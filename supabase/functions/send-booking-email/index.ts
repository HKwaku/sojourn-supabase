// supabase/functions/send-booking-email/index.ts
import "jsr:@supabase/functions-js/edge-runtime.d.ts"
import { serve } from "https://deno.land/std@0.224.0/http/server.ts"
import { Resend } from "npm:resend@3.4.0"

const resend = new Resend(Deno.env.get("RESEND_API_KEY") || "")
const ALLOWED_ORIGIN = Deno.env.get("ALLOWED_ORIGIN") || "*"

function corsHeaders() {
  return {
    "Access-Control-Allow-Origin": ALLOWED_ORIGIN,
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
  }
}

serve(async (req) => {
  // CORS preflight
  if (req.method === "OPTIONS") return new Response(null, { headers: corsHeaders() })

  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), {
      status: 405,
      headers: { "Content-Type": "application/json", ...corsHeaders() },
    })
  }

  try {
    const { booking } = await req.json()

    if (!booking?.guest_email || !booking?.confirmation_code) {
      return new Response(JSON.stringify({ error: "Missing booking fields" }), {
        status: 400,
        headers: { "Content-Type": "application/json", ...corsHeaders() },
      })
    }

    const from = `Sojourn Cabins <theteam@sojourngh.com>`
    const to = booking.guest_email as string
    const subject = `Your booking is confirmed — ${booking.confirmation_code}`

    const fmt = (n: number) =>
      new Intl.NumberFormat("en-GB", {
        style: "currency",
        currency: booking.currency || "GHS",
      }).format(Number(n || 0))

    // simple, clean HTML (you can brand this later)
    const html = `
      <div style="font-family:Inter,system-ui,-apple-system,Segoe UI,Roboto,Arial,sans-serif;color:#0f172a;max-width:640px">
        <h2 style="margin:0 0 12px">Booking confirmed! 🎉</h2>
        <p style="margin:0 0 16px">Thanks ${booking.guest_first_name || ""} ${booking.guest_last_name || ""}.</p>

        <table style="border-collapse:collapse;width:100%">
          <tr><td style="padding:8px 0;color:#64748b">Confirmation code</td><td style="padding:8px 0;font-weight:700;text-align:right">${booking.confirmation_code}</td></tr>
          <tr><td style="padding:8px 0;color:#64748b">Dates</td><td style="padding:8px 0;text-align:right">${booking.check_in} → ${booking.check_out}</td></tr>
          <tr><td style="padding:8px 0;color:#64748b">Room</td><td style="padding:8px 0;text-align:right">${booking.room_name}</td></tr>
          <tr><td style="padding:8px 0;color:#64748b">Nights / Adults</td><td style="padding:8px 0;text-align:right">${booking.nights} / ${booking.adults}</td></tr>
          <tr><td style="padding:8px 0;color:#64748b">Total</td><td style="padding:8px 0;font-weight:800;text-align:right">${fmt(booking.total)}</td></tr>
        </table>

        <p style="margin:16px 0 0">We’re excited to host you at Sojourn Cabins.</p>
        <p style="margin:0">Questions? Reply to this email and our team will help.</p>
      </div>
    `

    const { error } = await resend.emails.send({
      from,
      to,
      subject,
      html,
      reply_to: "theteam@sojourngh.com",
    })

    if (error) {
      return new Response(JSON.stringify({ error }), {
        status: 500,
        headers: { "Content-Type": "application/json", ...corsHeaders() },
      })
    }

    // optional: send a copy to the team
    const notify = Deno.env.get("ADMIN_NOTIFY")
    if (notify) {
      await resend.emails.send({ from, to: notify, subject: `New booking — ${booking.confirmation_code}`, html })
    }

    return new Response(JSON.stringify({ ok: true }), {
      headers: { "Content-Type": "application/json", ...corsHeaders() },
    })
  } catch (e) {
    return new Response(JSON.stringify({ error: e.message || String(e) }), {
      status: 500,
      headers: { "Content-Type": "application/json", ...corsHeaders() },
    })
  }
})
