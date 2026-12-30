// The two public web pages the App Store listing links to: the privacy policy and support.
// Plain HTML in DadBod's black and gold.

import type { Env } from "./env";

const UPDATED = "December 30, 2026";

function escape(s: string): string {
  return s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);
}

// The address on the pages unless the SUPPORT_EMAIL secret says otherwise. Written in two parts so
// it isn't picked up as easily by bots that collect addresses from code.
const DEFAULT_EMAIL = ["ryanbinkley", "gmail.com"].join("@");

function contact(env: Env): string {
  const email = (env.SUPPORT_EMAIL ?? "").trim() || DEFAULT_EMAIL;
  return `<a href="mailto:${escape(email)}">${escape(email)}</a>`;
}

function page(title: string, body: string): Response {
  const html = `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${title} · DadBod Lifts</title>
<style>
  :root { color-scheme: dark; }
  body { margin: 0; background: #000; color: #e8e4da; font: 17px/1.55 -apple-system, system-ui, sans-serif; }
  main { max-width: 680px; margin: 0 auto; padding: 32px 20px 64px; }
  h1 { color: #F5C842; font-size: 30px; line-height: 1.2; margin: 0 0 4px; text-transform: uppercase; letter-spacing: .5px; }
  h2 { color: #F5C842; font-size: 19px; margin: 32px 0 8px; }
  .updated { color: #9a958a; font-size: 14px; margin: 0 0 24px; }
  a { color: #F5C842; }
  ul { padding-left: 22px; }
  li { margin: 6px 0; }
  footer { margin-top: 40px; color: #9a958a; font-size: 14px; }
</style>
</head>
<body><main>
${body}
<footer><a href="/privacy">Privacy policy</a> · <a href="/support">Support</a></footer>
</main></body>
</html>`;
  return new Response(html, { headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "public, max-age=300" } });
}

export function privacyPage(env: Env): Response {
  return page("Privacy policy", `
<h1>Privacy policy</h1>
<p class="updated">DadBod Lifts · Updated ${UPDATED}</p>
<p>DadBod Lifts is a workout log. It keeps what it needs to save your workouts and show your progress,
and nothing else. There are no ads, no tracking, and your information is never sold or shared for marketing.</p>

<h2>What DadBod keeps</h2>
<ul>
  <li><strong>Your sign-in.</strong> A random identifier from Sign in with Apple. DadBod never sees your
  Apple password and doesn't ask for your email address.</li>
  <li><strong>Your name</strong>, if you share it when you sign in or type it in the app.</li>
  <li><strong>Your workouts.</strong> The workouts you write and the sets you log: exercises, weights, reps,
  times and dates.</li>
  <li><strong>Your trainer and clients</strong>, when you link with them using an invite code.</li>
</ul>

<h2>Who can see it</h2>
<p>You, and the people you link with in the app: your trainer, or the clients you train. They can see the
workouts you do together, the sets logged in them, and your progress. Nobody else can.</p>

<h2>Services DadBod uses</h2>
<ul>
  <li><strong>Cloudflare</strong> runs DadBod's server and stores its database.</li>
  <li><strong>Anthropic (Claude)</strong> reads workouts you write, if you allow it. Only the lines of the
  workout are sent, not your name or account. You choose the first time you write a workout, and can change
  it any time in People › Read workouts with AI. With it off, DadBod reads workouts with simple rules instead.</li>
  <li><strong>Apple</strong> handles Sign in with Apple and delivers the app.</li>
</ul>

<h2>Apple Health</h2>
<p>If you turn on <em>Save workouts to Apple Health</em> (in People), DadBod saves each workout you log to
Apple Health on your iPhone, as strength training with when it started and ended. The only thing it
reads from Apple Health is your workouts, so it doesn't save one twice when your Apple Watch or another
app already saved it. Nothing from Health is sent to DadBod's server or anyone else. You can turn it off
in the app, or in the Health app.</p>

<h2>Deleting your information</h2>
<p>In the app, go to People › Delete my account. That removes your account, your sets and the workouts you
wrote straight away. Workouts you did with other people stay in their history, without your sets.</p>

<h2>Children</h2>
<p>DadBod isn't meant for children under 13 and doesn't knowingly keep information about them.</p>

<h2>Changes</h2>
<p>If this policy changes, the new version will be posted here with a new date.</p>

<h2>Contact</h2>
<p>Questions about privacy: ${contact(env)}.</p>
`);
}

export function supportPage(env: Env): Response {
  return page("Support", `
<h1>DadBod Lifts support</h1>
<p class="updated">Questions, problems or ideas: ${contact(env)}</p>

<h2>How do I start?</h2>
<p>Sign in with Apple. Then tap <em>Write a workout</em> and type it the way you normally would, one
exercise per line, or tap <em>Start an empty workout</em> and add exercises as you go.</p>

<h2>How do I link with my trainer or a client?</h2>
<p>Go to People and tap <em>Invite my trainer</em> or <em>Invite a client</em>, then send them the code.
They enter it under People › I have a code. A code works once, for 7 days.</p>

<h2>Something looks wrong in my workout</h2>
<p>Tap the ⋯ next to an exercise to change how it's logged (weight, time or reps), or the trash can to
remove it from the workout. Two names for the same exercise can be merged in the Exercises tab.</p>

<h2>How do I delete my account?</h2>
<p>People › Delete my account. It removes your account and your workouts straight away.
See the <a href="/privacy">privacy policy</a>.</p>
`);
}
