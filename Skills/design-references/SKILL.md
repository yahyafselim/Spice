---
name: Local design references
triggers: design references, ui references, inspiration, reference design, dashboard, settings page, onboarding, design an app, hero section, hero layout, landing page, icon system, svg icons, data table, cta, call to action, iconography, product demo, landing page layout
---
Prescience [[UI Design/Visual recipes]] · Adapt structure and rhythms to the user's actual content. Use local assets only. Do not invent testimonials or numbers.

For a landing page, align a concise offer with one action, adjacent proof and an outcome. Use a real target and replace example copy. Stack in DOM order.
<section class="hero"><div><h1>Selected work</h1>
<a href="#work">Explore projects
<svg aria-hidden="true" width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12h14m-6-6 6 6-6 6"/></svg></a></div>
<figure><img src="work.webp" alt="Describe the actual work"><figcaption>Role and outcome</figcaption></figure></section>
.hero{display:grid;gap:clamp(1rem,4vw,4rem);align-items:center}
.hero figure{margin:0}
.hero img{display:block;width:100%;height:auto}
.hero a{display:inline-flex;align-items:center;gap:.5rem;min-height:44px}
@media(min-width:52rem){.hero{grid-template-columns:minmax(0,5fr) minmax(0,7fr)}}
For a consistent icon set, repeat the same stroke, viewBox and optical alignment. Label icon-only buttons. For product demos include a still and playback controls.

Dashboard: show a decision and time range first. Localize two-dimensional scrolling:
<div class="data" tabindex="0" role="region" aria-label="Orders"><table><caption>Orders</caption><thead><tr><th scope="col">Date</th><th scope="col">Total</th></tr></thead><tbody></tbody></table></div>
.data{min-width:0;overflow:auto}
.data table{width:100%;font-variant-numeric:tabular-nums}
.data :is(th,td):last-child{text-align:end}
For settings group inputs in fieldsets with legends. In onboarding preserve form values on Back. Test missing assets, long labels and empty data.
