# DESIGN_PARITY - Screenshot-Driven 1:1 Visual Contract

**Status:** AUTHORITATIVE VISUAL SPECIFICATION  
**Supersedes:** the earlier short-form `05_DESIGN_PARITY.md`  
**Reference set:** 71 approved prototype screenshots in `design-reference/screenshots/`  
**Primary surfaces:** native iOS and shared web product  
**Founder requirement:** preserve the approved app design concept approximately 99%, changing only what is required for native quality, accessibility, security, newer founder decisions, or real provider behavior.

## 0. Why this file exists

The screenshot set is not inspiration. It is the visual baseline. An implementation agent must not reinterpret Cosign into a different design system because another layout is easier, more conventional, or more fashionable. The goal is a faithful native recreation of the approved concept, not a redesign.

Every screenshot in the reference folder was individually reviewed for this specification. Each screen below has its own visual contract. A screen is not visually complete until it has been compared side by side against its named reference image.

The old HTML prototype is not production source. Do not port its code. Do not reproduce browser bugs. Rebuild the approved appearance and interaction intent natively.

## 1. What "1:1" means for Cosign

1:1 means all of the following stay recognizably the same unless a later founder decision overrides them:

- information hierarchy
- placement order of major sections
- relative visual weight
- content density
- lavender and white identity
- typography mood and weight relationships
- card shapes and surface treatment
- CTA shape and emphasis
- top bar composition
- bottom navigation rhythm
- segmented controls and chips
- category labels for TikTok Shop, UGC, and Meta Ads
- sheet presentation
- profile/avatar treatment
- spacing rhythm
- amount of empty space
- rank and quest presentation
- campaign card composition
- profile setting organization
- creator versus brand visual consistency

1:1 does **not** mean reproducing the browser frame, its desktop gutters, broken overlap behavior, tiny inaccessible text, or fixed web pixels on an iPhone. The reference screenshots contain two capture sizes: 1280x720 onboarding captures and 639x776 in-app captures. Native iOS must use equivalent proportions within the actual device safe area.

## 2. Hard visual rules

### 2.1 Color system

The screenshots establish this family. Exact production tokens may be tuned from the source artwork, but they must remain in this neighborhood and preserve the same relationships.

| Token | Screenshot-derived target | Use |
| --- | --- | --- |
| `canvas.light` | approximately `#F7F6FB` | page background |
| `surface.primary` | `#FFFFFF` | cards, sheets, fields |
| `surface.soft` | approximately `#F0EFF6` | soft panels, selected backgrounds |
| `lavender.wash` | approximately `#EAE5F8` | hero wash, top chrome, quiet selected areas |
| `purple.primary` | approximately `#725DDF` to `#7C66EB` | CTA, selected navigation, primary accents |
| `purple.deep` | approximately `#6B4ECB` | active icons, dark emphasis |
| `purple.soft` | approximately `#A192E3` | gradients, orb highlights |
| `text.primary` | near black, approximately `#17151C` to `#25232A` | titles and key values |
| `text.secondary` | cool gray, approximately `#8C8994` | helper copy, metadata |
| `border.soft` | approximately `#E8E5EE` | card and field separators |
| `canvas.dark` | approximately `#09090B` | dark onboarding and dark mode base |
| `surface.dark` | approximately `#17161D` | dark cards/sheets |

The primary purple can use a subtle vertical or diagonal gradient when the screenshot does. Do not replace the palette with blue, neon violet, or generic iOS indigo.

### 2.2 Surface grammar

- Main pages sit on a very light lavender-gray canvas.
- Cards are mostly white with very soft gray-purple borders or low-opacity shadows.
- Card radii read as approximately 14 to 18 points on mobile.
- Large sheets use noticeably larger top corner radii, approximately 22 to 28 points.
- CTA pills are strongly rounded, approximately 20 to 26 points depending on height.
- Inputs are rounded rectangles with restrained borders and little or no shadow.
- The design uses depth selectively. Avoid making every card float.
- The glossy orb is a special motif, not a universal component.

### 2.3 Typography hierarchy

Preserve the prototype font mood and its strong, compact hierarchy. If the exact typeface is unavailable, use a metrically similar licensed/system substitute and retune spacing rather than changing the visual personality.

Approximate visual tiers from the screenshots:

- large onboarding title: 26 to 32 pt, bold or heavy
- major in-app greeting/title: 26 to 32 pt, bold
- page title: 22 to 28 pt, bold
- campaign title: 18 to 24 pt, bold
- card heading: 15 to 18 pt, semibold/bold
- body copy: 13 to 15 pt
- helper/meta: 11 to 13 pt
- uppercase micro-label: 9 to 11 pt with letter spacing
- bottom navigation label: 9 to 11 pt, never smaller in native production

### 2.4 Spacing rhythm

The reference uses generous outer whitespace but relatively compact internal content.

- native outer content inset: target 16 to 20 pt
- card internal padding: target 14 to 18 pt
- major section gap: target 22 to 30 pt
- card-to-card gap: target 10 to 14 pt
- field-to-field gap: target 10 to 14 pt
- heading-to-body gap: target 4 to 8 pt
- bottom content padding must clear the native tab bar by at least 16 pt

Do not compress cards until text touches borders. Do not spread the app into oversized empty desktop-style whitespace on iPhone.

### 2.5 Header contract

In app screens use the same basic header language:

- Cosign wordmark at upper left
- optional small status/sample mark only in demo builds, never production
- role/demo switch only for authorized staff or demo mode according to current founder rules
- notification icon near upper right
- circular profile/avatar or brand logo control at far right
- pale lavender header surface or blend into the page background
- no header overlap when scrolling

For regular production users, remove the public Creator/Brand switch while preserving spacing balance. Do not fill the gap with unrelated controls.

### 2.6 Bottom navigation contract

Creator reference navigation uses six destinations:

`Desk / Board / Community / Deals / Training / Office`

Brand reference navigation uses five:

`Desk / Campaigns / Creators / Contracts / Inbox`

The screenshot rhythm is:

- white rounded navigation surface
- centered line icons
- short labels below icons
- selected item gets pale lavender backing plus purple icon/text
- unselected items remain low-contrast gray
- bar floats visually above the canvas but sits safely above the home indicator

Native implementation may alter exact geometry to meet safe-area and accessibility needs. It may not delete destinations or hide them behind an arbitrary menu without a founder-approved navigation change.

### 2.7 Sheet contract

Many detail screens are presented as bottom sheets over a dimmed parent screen.

Required look:

- background remains visible and darkened
- sheet is white/light with large top corner radius
- small centered grabber where appropriate
- close control at top right
- content scrolls inside the sheet
- primary CTA anchors near the lower safe area when helpful
- sheet must never trap the user

Native `.sheet`, presentation detents, or custom presentation may be used, but the resulting composition must look like the reference.

### 2.8 Inputs and selection controls

- white input fields
- light border
- medium radius, approximately 10 to 14 pt
- labels sit outside or directly above fields
- helper copy uses secondary gray
- selected chips/cards use lavender fill or purple border
- checkmarks/radio indicators remain compact
- selection grids should not become giant black pills

### 2.9 Category identity

TikTok Shop, UGC, and Meta Ads must remain instantly distinguishable.

The reference uses small category pills/accent colors while keeping the overall Cosign palette unified. Preserve this behavior, but increase native legibility where necessary. Category cues may include:

- badge label
- icon
- accent color
- tiny dot/mark

Do not rely on color alone. Do not make the category label the brand logo.

### 2.10 Motion

Motion must be restrained and polished:

- opening logo/welcome transition
- short sheet entrance/exit
- selection state transition
- subtle tab/segment transition
- light success confirmation

Do not animate entire forms when validation fails. Respect Reduce Motion.

## 3. Screenshot inventory and review protocol

There are 71 approved references. Before marking any corresponding production screen visually complete:

1. Open the exact screenshot listed in the section.
2. Render the native/web screen with equivalent representative content.
3. Compare side by side at matched logical width.
4. Check hierarchy, relative spacing, surface shapes, typography weights, category distinction, and control placement.
5. Fix visible drift before moving on.
6. Capture a new implementation screenshot for review.
7. Do not change the gold reference screenshot.

For automated regression after the native layout stabilizes, add snapshot tests on the selected reference simulator sizes. The native snapshot becomes the regression baseline only after founder review confirms it matches the approved screenshot concept.

## 4. Individual screenshot contracts
### REF-001 - Welcome and sign-in

**Capture:** 1280x720 landscape prototype capture.  
**Purpose:** first signed-out screen and strongest expression of the onboarding identity.

**Visual read**

- The actual app content is a narrow centered column on an extremely pale lavender-gray field.
- A large soft lavender glow blooms behind the logo tile and fades outward without a hard boundary.
- The logo tile is a rounded white square with a soft floating shadow. The purple signature mark is centered.
- `Get cosigned.` is heavy and visually dominant beneath the logo. The original reference left aligns it; the later founder-approved `AUTH-054` decision centers it within the auth column.
- The supporting sentence is muted gray, one compact block, deliberately lower contrast, and centered with the welcome heading.
- Three full-width pill buttons stack vertically: Apple is black, Google is white, email is white.
- White buttons have a faint outline/shadow so they remain distinct from the background.
- Terms/Privacy copy is tiny and quiet at the bottom of the action stack.
- The screen feels calm because most of the viewport is empty.

**1:1 requirements**

- Preserve the logo tile scale relationship to the headline.
- Preserve the three-button vertical stack and ordering.
- Preserve the black Apple CTA as the highest-contrast authentication route.
- Preserve the lavender aura and very light canvas.
- Center the `Get cosigned.` and `Welcome back.` headings and the welcome supporting copy. Keep sign-in and signup form labels and fields left aligned.
- Native iPhone version should use the full screen width with approximately 24 to 32 pt horizontal safe padding instead of recreating desktop gutters.

**Do not drift into**

- a right-aligned auth heading
- a large marketing illustration
- a gradient-filled entire background
- social login icon-only buttons
- multiple extra signup cards


### REF-002 - Creator Desk, populated demo

**Capture:** 639x776 in-app reference.  
**Purpose:** daily creator home.

**Visual read**

- Pale lavender header with Cosign wordmark left, role/demo control centered-right, bell and circular avatar at far right.
- Date is small gray text above a large bold `Good evening, Demo.` greeting.
- A small lavender `Your signature` pill sits to the right of the greeting zone.
- The earnings/progress hero is a large white card with rounded corners, thin border, subtle shadow, oversized dollar value, a horizontal progress bar, and four tiny proof metrics along the bottom.
- The `ON FILE` stamp adds a slightly playful physical-document cue.
- `Your next small win` is a separate slim white card with a tiny sparkle tile at left and disclosure arrow at right.
- `Open postings` is a bold section heading with a short purple underline accent rather than a full-width divider.
- Campaign card uses brand avatar/logo, brand name, star rating, category chip, large campaign title, bold pay line, and quiet metadata.
- Bottom navigation is a rounded white six-item bar. Selected Desk item has pale lavender background.

**1:1 requirements**

- Preserve the vertical order: greeting, money/progress hero, small win, open postings.
- Preserve the contrast between the large hero and the slimmer small-win card.
- Preserve the short underline accent below section headings where used.
- Preserve campaign card density and bold pay hierarchy.
- For production regular users, omit the public role switch per founder decision while keeping the same header balance.
- Remove `SAMPLE` outside demo builds.

**Do not drift into**

- dashboard grids of many equal cards
- giant analytics charts
- a social-feed aesthetic
- a full-width purple header


### REF-003 - Role choice

**Capture:** 1280x720 onboarding reference.  
**Purpose:** route a new account into Creator or Brand onboarding.

**Visual read**

- Narrow centered onboarding column with substantial whitespace.
- Small Cosign wordmark in the upper left of the column.
- Thin step/progress language sits near the top and stays visually quiet.
- Large bold question `Are you a creator or a brand?` anchors the screen.
- Creator and Brand are two equal white selectable cards in one row.
- Selected state is communicated by a small purple circular indicator and subtle border/fill change, not an oversized background.
- Each card has a short title and brief explanatory copy.
- A single wide purple pill CTA sits directly beneath the choice row.

**1:1 requirements**

- Keep the two choices visually equal.
- Keep role explanation concise.
- Preserve a single Continue action after selection.
- This screen may route to fully separate Creator and Brand signup flows. Do not reuse one mutable role form afterward.


### REF-004 - Creator Board, populated

**Capture:** 639x776.  
**Purpose:** campaign discovery.

**Visual read**

- Same compact top chrome as Creator Desk.
- Search field spans most of the content width with quiet gray placeholder text.
- `Browse campaigns` heading is bold and compact.
- Category filter row is horizontal and minimal: All selected dark, then TikTok Shop, UGC, Meta Ads.
- Campaigns are large stacked white cards with light borders and generous rounding.
- Each card begins with brand identity and rating, then campaign title, bold compensation, muted deliverable summary, and compact footer/status metadata.
- Cards are separated by a narrow gap, not large feed spacing.
- Bottom bar remains fixed and Board is visibly selected.

**1:1 requirements**

- Preserve search-first layout.
- Preserve compact filter row rather than a filter drawer as the primary control.
- Preserve vertically stacked full-width campaign cards.
- Category chip must remain obvious enough that one brand can have three different deal types without confusion.


### REF-005 - Appearance choice, light preview selected

**Capture:** 1280x720.  
**Purpose:** first-run theme selection.

**Visual read**

- Same centered onboarding column and lavender glow language as Welcome.
- Logo tile floats above the headline.
- `Light or dark?` is centered, unlike the Welcome headline.
- Two preview cards sit side by side. Light selected state has a purple outline/accent.
- The previews show miniature app chrome rather than abstract color swatches.
- Wide purple Continue button sits below.
- Small note explains the setting can change later.

**1:1 requirements**

- Show real miniature surface previews.
- Keep two options side by side.
- Continue stays one clear full-width CTA.
- The opening experience remains light until the selection is confirmed.


### REF-006 - Appearance choice, dark preview selected

**Capture:** 1280x720.  
**Purpose:** dark-state counterpart to REF-005.

**Visual read**

- Entire central experience switches to near-black rather than simply darkening individual controls.
- Purple glow remains visible but more saturated against the dark canvas.
- Text becomes white/off-white with muted gray secondary copy.
- Preview cards stay legible with clear selected outline.
- Purple CTA is more luminous in dark mode.

**1:1 requirements**

- Dark mode must be designed as its own palette.
- Do not use pure black everywhere. Preserve layered near-black surfaces.
- Retain purple glow and identity.
- Avoid any light flash when restoring a saved dark preference after onboarding.


### REF-007 - Creator TikTok Shop campaign detail

**Capture:** 639x776.  
**Purpose:** inspect a Shop campaign before application.

**Visual read**

- Presented as a large white sheet over the dimmed Board.
- Brand row at top uses small logo/avatar, `Lumen Skin`, rating, and a pink/red TikTok Shop chip.
- Large title `Daily C Glow Serum` follows.
- Product media is a distinct gallery card with three square/portrait images in a horizontal row.
- Compensation and deliverables live in a separate rounded white information card.
- Brief copy is compact, text-led, and uses hierarchy rather than decorative graphics.
- Additional account/privacy explanation appears in muted gray containers.
- Close control remains at upper right.

**1:1 requirements**

- Keep product images above the long-form terms/brief for Shop.
- Keep brand identity and category visible before the title.
- Keep compensation bold and immediately scannable.
- Do not make this a full unrelated page if a native sheet can preserve the same visual relationship.


### REF-008 - Creator setup, lower identity section

**Capture:** 1280x720.  
**Purpose:** lower portion of Tell us about you.

**Visual read**

- Long onboarding form remains a narrow center column with pale lavender side fields.
- Existing social account rows continue above.
- `I have another account` is a small inline action rather than a giant button.
- Experience choices use compact radio-card rows in a two-column grid.
- Campaign type interests use small selectable chips/cards.
- Optional intro is a larger rounded textarea.
- Selection states use lavender fill and purple check/indicator.

**1:1 requirements**

- Preserve the calm multi-section form rhythm.
- Preserve compact two-column choice grids where width allows.
- On iPhone, collapse only as needed while preserving order and density.
- Optional fields must remain visually secondary.


### REF-009 - TikTok Shop application sheet

**Capture:** 639x776.  
**Purpose:** submit one application from Shop detail.

**Visual read**

- Continuation of the same campaign sheet, scrolled lower.
- Compensation and brief stay visible above application controls, reinforcing context.
- `TikTok Shop account` area is a soft card explaining the required identity.
- Pitch textarea is full-width with subtle border.
- Primary `Apply to partnership` purple pill anchors the bottom.
- Tiny privacy/terms helper sits beneath.

**1:1 requirements**

- Application controls stay visually attached to the campaign detail, not a disconnected wizard.
- Preserve account requirement explanation immediately before pitch.
- Preserve one dominant apply CTA.


### REF-010 - Creator setup, top

**Capture:** 1280x720.  
**Purpose:** first detailed creator onboarding form.

**Visual read**

- Small wordmark and step/progress line at top.
- Bold `Tell us about you` heading followed by short helper text.
- Display name field is the first input.
- `Your public social accounts` begins a vertically stacked set of platform rows.
- Each row is a white rounded input with platform name at left and handle/link content at right.
- Spacing is tight but not cramped. Inputs share identical height and radius.

**1:1 requirements**

- Preserve platform-row visual consistency.
- In production, connection state can be richer, but the list must remain this clean.
- Do not introduce a separate late-stage handle-only modal that breaks this flow.


### REF-011 - Creator UGC campaign detail

**Capture:** 639x776.  
**Purpose:** inspect a UGC offer.

**Visual read**

- Same white sheet language as Shop, maintaining product consistency.
- Brand row and UGC chip precede `Everyday Hydration Routine`.
- No product image gallery. The sheet moves directly into compensation and deliverables.
- Pay is bold: total plus per-video information.
- Brief is text-dominant.
- A dedicated account-selection/visibility section appears below with multiple account rows and green status checks.

**1:1 requirements**

- Preserve the absence of Shop product imagery.
- Account requirements must be visually prominent for UGC when the brief requires them.
- Maintain the same sheet scaffolding as the other campaign types.


### REF-012 - UGC application, account selection state

**Capture:** 639x776.  
**Purpose:** apply to UGC with relevant accounts.

**Visual read**

- Several linked account rows are shown inside a clean list with green circular checks.
- Platform/handle information is compact, with secondary metadata beneath.
- Optional pitch textarea follows the account list.
- Full-width purple `Apply to partnership` CTA anchors the bottom.

**1:1 requirements**

- Keep deal-account selection separate from public featured-account settings.
- Preserve readable list rows and clear eligibility state.
- Do not turn account selection into a dense table.


### REF-013 - Creator Meta Ads campaign detail

**Capture:** 639x776.  
**Purpose:** inspect a Meta Ads opportunity.

**Visual read**

- Same sheet scaffold, with Meta Ads category label near the campaign title.
- No Shop gallery.
- Compensation reads as a flat fee and deliverables list creative concepts/video range.
- Brief copy emphasizes ad permission/usage concepts.
- Instagram identity requirement appears lower in a single-account card.

**1:1 requirements**

- Preserve the visually simpler account requirement compared with multi-account UGC.
- Keep flat fee dominant.
- Keep Meta Ads distinct through category badge and copy, not a wholly different visual system.


### REF-014 - Meta Ads application

**Capture:** 639x776.  
**Purpose:** apply to a Meta Ads campaign.

**Visual read**

- Compensation and brief remain visible above the application area.
- Instagram profile requirement is a single compact verified/eligible row.
- Optional pitch follows.
- Purple full-width apply CTA remains the visual endpoint.

**1:1 requirements**

- Keep the application visually lighter than UGC when only one identity is relevant.
- Preserve the common application footer so all campaign types feel part of one product.


### REF-015 - Creator Deals empty state

**Capture:** 639x776.  
**Purpose:** honest first-use state for accepted work.

**Visual read**

- Standard header and bottom navigation, Deals selected.
- `My deals` title is large and left aligned.
- Two small collapsed/quiet rows near the top represent contracts/other deal groupings.
- Large open white area carries centered `No campaigns yet` copy and a short explanation.
- No illustration, confetti, or fake content.

**1:1 requirements**

- Production first-use Deals should remain sparse and truthful.
- Do not seed fake pending applications.
- Empty-state copy should remain calm and compact.


### REF-016 - Training locked / coming soon

**Capture:** 639x776.  
**Purpose:** show future learning without pretending it exists.

**Visual read**

- `Training` page title and small locked/coming-soon indicator at top.
- Main hero is a wide lavender-tinted card with strong headline on left and glossy purple orb on right.
- Three learning track rows sit below under `Three useful tracks`.
- Each row has small icon tile, title, one-line description, and quiet locked/soon status.
- Orb creates depth but is contained within the hero.
- Training selected in bottom nav.

**1:1 requirements**

- Preserve the orb and lavender hero composition.
- Keep track rows simple and clearly unavailable.
- No tappable fake lesson UI until lessons exist.


### REF-017 - Office overview and quests

**Capture:** 639x776.  
**Purpose:** creator identity, rank, credits, quests, and next earnings goal.

**Visual read**

- `Office` title appears above a deep purple gradient rank card.
- Rank card uses a small gold/yellow badge icon, rank title (`Icon` in reference), large credit number, progress rule, and concise status copy.
- Below is a white `Your next small win` card with task title and a small `Open quest` pill.
- `Next: $1,000` earnings milestone card follows with simple progress, current value, and wallet link.
- Purple rank card is the strongest non-white surface on the page.

**1:1 requirements**

- Preserve one dominant rank hero, not many progression cards.
- Preserve high contrast white-on-purple content.
- Keep quests and money milestones visually separate.


### REF-018 - Rank path, upper portion

**Capture:** 639x776.  
**Purpose:** full progression ladder.

**Visual read**

- Presented as a white sheet over the Office page.
- `Cosign ranks` heading plus short explanatory copy.
- Each rank is a separate rounded white row/card with a colored circular badge at left, name and threshold text, and earned/current state at right.
- Rows use different badge colors but identical geometry.
- Progression reads vertically and calmly rather than as a game map.

**1:1 requirements**

- Preserve the vertical card ladder.
- Preserve one badge color per rank and identical row anatomy.
- Rank names/thresholds may follow latest founder decision, but visual structure stays the same.


### REF-019 - Rank path, lower portion

**Capture:** 639x776.  
**Purpose:** show later ranks and current/top state.

**Visual read**

- Continues same ladder with later ranks.
- Final/current rank uses a stronger purple outline and `Current` indicator.
- A short unlock/perk description appears under each rank.
- Footer copy explains that more ranks can be added later as Cosign grows.

**1:1 requirements**

- Current state must be visually stronger without changing row size.
- Do not add oversized trophies or arcade-style effects.


### REF-020 - Creator Wallet

**Capture:** 639x776.  
**Purpose:** wallet balance, withdrawal, category earnings, and payout history.

**Visual read**

- `Available to withdraw` label sits above a large dollar value.
- Primary purple `Withdraw to bank` button sits beside/above a quiet pending amount indicator.
- `Lifetime earnings` appears as a separate value with a row of milestone chips.
- `By category` is a simple white list with TikTok Shop, UGC, and Meta Ads labels and right-aligned dollar values.
- `Payouts` section begins lower on the page.
- Overall page is intentionally financial but still visually simple.

**1:1 requirements**

- Preserve strong available-balance hierarchy.
- Preserve category list rather than a pie chart.
- Payment state copy must reflect real processor states.
- Current minimum withdrawal behavior belongs in product logic, not visual redesign.


### REF-021 - Community Friends, top

**Capture:** 639x776.  
**Purpose:** friend search and incoming request management.

**Visual read**

- `Community` large title.
- Wide segmented control directly below with Friends selected and Circles unselected.
- `Friends` heading, descriptive copy, username/search field, and compact purple `Send request` button.
- Incoming request card includes circular portrait, name/handle, small trait/category chips, profile-link copy, and clearly separated Decline and Accept buttons.
- Accept is purple; Decline is quiet/neutral.

**1:1 requirements**

- Preserve Friends/Circles as one destination with stable segment switch.
- Preserve clear Accept versus Decline visual separation.
- Circular portrait is required in friend/request rows.


### REF-022 - Community Friends, list and discovery

**Capture:** 639x776.  
**Purpose:** existing friends and suggested creators.

**Visual read**

- Existing friend cards show small chips/metadata and a row of actions such as Analytics, Message, Remove.
- Actions are compact, with Message as purple primary.
- `Find creators` list below uses circular colored initials/portraits, name, muted metadata, and right-aligned `Add friend` buttons.
- List is dense enough to scan many people without feeling like a contact-management table.

**1:1 requirements**

- Keep actions horizontal and compact.
- Avoid oversized profile cards for every friend.
- Maintain circular avatars and clear purple primary actions.


### REF-023 - Friend shared analytics sheet

**Capture:** 639x776.  
**Purpose:** view analytics a friend explicitly shares.

**Visual read**

- Bottom sheet over dimmed Community screen.
- Friend name and handle at top.
- Four analytics tiles arranged in a 2x2 grid with large numeric values and tiny labels.
- `Shared account snapshot` section below lists the relevant account/category context.
- Full-width purple `Message Dev Patel` CTA anchors the bottom.

**1:1 requirements**

- Preserve the compact 2x2 metrics grid.
- Shared data must be opt-in in production.
- Do not add private deal data to this sheet.


### REF-024 - Friend one-to-one chat

**Capture:** 639x776.  
**Purpose:** simple private creator-to-creator conversation.

**Visual read**

- Large white chat sheet overlays Community.
- Header contains person name, muted descriptor, and close control.
- Messages use asymmetrical neutral and purple bubbles, with outgoing purple aligned right.
- Conversation area is mostly white space.
- Composer is a low rounded field at bottom with circular purple send button.

**1:1 requirements**

- Keep chat minimal and spacious.
- Do not add analytics/payment controls into the thread.
- Bubble corners and widths should feel native but preserve this quiet composition.


### REF-025 - Creator Circles directory

**Capture:** 639x776.  
**Purpose:** browse circles and understand rank access.

**Visual read**

- Community title and same Friends/Circles segmented control, Circles selected.
- `Creator circles` heading and concise helper text.
- `Your circle access` section shows progress/unlock information in a slim card with a horizontal purple progress line.
- Circle cards are white rounded surfaces with a colored mark at left, circle title, descriptor, compact chips, member/status metadata, and right-aligned `Open circle` style action.

**1:1 requirements**

- Keep rank access explanation compact at the top.
- Keep circles as cards, not Discord-like channel list chrome.
- Preserve color differentiation without mixed geometric icon clutter.


### REF-026 - Create Circle form

**Capture:** 639x776.  
**Purpose:** create a new Creator Circle.

**Visual read**

- White bottom sheet over dimmed Circles directory.
- Bold `Create a circle` heading and short helper.
- Form fields stack vertically: Circle name, Focus dropdown, short description/purpose.
- Fields are wide white rounded inputs with clear labels.
- Single full-width purple `Create circle` CTA anchors bottom.

**1:1 requirements**

- Preserve short, simple creation flow.
- Do not turn into a multi-page community setup wizard.


### REF-027 - Create Circle, Other focus expanded

**Capture:** 639x776.  
**Purpose:** state variation when focus is Other.

**Visual read**

- Same sheet geometry as REF-026.
- Selecting `Other` reveals an additional `Describe the focus` field between Focus and purpose.
- Added field does not radically reflow or flash the sheet.

**1:1 requirements**

- Dynamically reveal the extra field in place.
- Preserve entered values and scroll position.
- Keep Create button fixed/accessible.


### REF-028 - Circle Announcements

**Capture:** 639x776.  
**Purpose:** announcement channel inside a circle.

**Visual read**

- Standard app chrome with a small `All circles` back link.
- Circle header card contains colored circle mark, name `Shop Creators`, descriptor, and member count/status.
- Two-tab segment below circle header: Main chat and Announcements, with Announcements selected.
- Empty state occupies the center with `This section is ready` style copy.
- Composer at bottom remains present but should respect posting permissions.

**1:1 requirements**

- Keep circle identity visible above channels.
- Keep channel switch compact and directly below header.
- Brand/circle permissions may change composer availability, not the visual hierarchy.


### REF-029 - Circle Main chat

**Capture:** 639x776.  
**Purpose:** main shared conversation in a circle.

**Visual read**

- Same structure as Announcements with Main chat selected.
- Center empty-state copy explains the space is ready.
- Composer stays low and unobtrusive with purple circular send button.

**1:1 requirements**

- Preserve channel switch and circle header exactly as the Announcements counterpart.
- Do not shrink the room into a tiny popup.


### REF-030 - Creator Notifications sheet

**Capture:** 639x776.  
**Purpose:** actionable creator event center.

**Visual read**

- Large white sheet over dimmed background.
- `Notifications` bold heading.
- Request notification card includes portrait, identity details, contextual text, and separated Decline/Accept actions.
- Secondary notification cards are plain white rounded rows with title and brief copy.
- `Quest complete` appears as a distinct event lower in the feed.
- Density is compact and readable, not a full social feed.

**1:1 requirements**

- Keep role-relevant event cards compact.
- Deep-link behavior changes state, not visual anatomy.
- Never mirror brand-only events here.


### REF-031 - Friend profile details / request profile

**Capture:** 639x776.  
**Purpose:** inspect another creator before accepting friendship.

**Visual read**

- Large white sheet with circular portrait and identity header.
- Name, handle, niche/trait chips near top.
- `About` text follows.
- Three compact statistic tiles in one row show creator summary numbers.
- Creative Signature chips follow.
- Featured accounts are rendered as clean horizontal rows with platform marks and right-aligned account data.
- Bottom actions are separated: neutral Decline, purple Accept request.

**1:1 requirements**

- Preserve portrait-first hierarchy.
- Friend view stays lighter than brand applicant due-diligence profile.
- Keep bottom actions distinct and comfortably spaced.


### REF-032 - Creator Edit profile, top

**Capture:** 639x776.  
**Purpose:** unified profile/settings editor entry.

**Visual read**

- White sheet with `Edit profile` heading.
- Profile picture row at top uses circular avatar placeholder, explanatory copy, and compact `Upload` button.
- `Personal details` section follows with Name, Cosign username, Email, Phone number fields.
- Inputs are full-width white rounded fields with labels above.
- Purple `Save profile` CTA stays near bottom edge in the capture.

**1:1 requirements**

- Keep one avatar-edit entry point.
- Do not show crop controls until an image is selected.
- Preserve unified settings sheet rather than scattering profile edits.


### REF-033 - Creator Edit profile, lower preferences/accounts

**Capture:** 639x776.  
**Purpose:** lower profile configuration.

**Visual read**

- Optional about/bio textarea at top of capture.
- Creator experience choices use compact radio grid.
- Campaign preference chips/cards live in a bordered white section.
- `Featured accounts` lists platform, handle, verification state, and small Edit action.
- Full-width purple Save remains the single terminal CTA.

**1:1 requirements**

- Preserve section grouping and breathing room.
- Account rows must update in place rather than flashing/reloading the sheet.


### REF-034 - Creator profile niches and Creative Signature editor

**Capture:** 639x776.  
**Purpose:** edit public identity tags.

**Visual read**

- Dense but orderly two-column selectable chip/card grid for niches.
- Selected niches use pale lavender fill and purple circular check.
- Thin purple progress/selection-count line separates sections.
- `3-5 traits that describe your work` section uses the same two-column grammar.
- Save button remains full-width purple at bottom.

**1:1 requirements**

- Use the same selection component for niches and signature traits.
- Preserve the 1-5 and 3-5 count behavior visually.
- Do not replace with freeform tags as the primary interaction.


### REF-035 - Creator settings controls

**Capture:** 639x776.  
**Purpose:** payout/tax, notifications, leaderboard, appearance, support, bug report, replay setup, logout.

**Visual read**

- Continues the white profile sheet.
- Settings are a vertical list of slim rows separated by hairlines/space.
- `Payout & tax` row shows status text and a small state indicator.
- Push notifications and Public in leaderboard use compact switches aligned right.
- Appearance uses a small Light/Dark segmented control aligned right.
- Contact support, Report a bug, Prototype report inbox, Replay first-time setup are disclosure rows.
- `Log out` uses red text.
- Full-width Save remains at bottom.

**1:1 requirements**

- Preserve slim settings-row language.
- Keep destructive Log out visually distinct.
- Production may remove demo-only `Prototype report inbox` and replay controls without replacing them with filler.


### REF-036 - Contact support sheet

**Capture:** 639x776.  
**Purpose:** simple support handoff.

**Visual read**

- Small white bottom sheet over dimmed app.
- Bold `Contact support` heading.
- One short explanation.
- Single wide purple CTA `Email support@cosign.app` in prototype.
- Tiny privacy/context note below.

**1:1 requirements**

- Keep support entry lightweight.
- Production destination may be email or support form according to support setup, but maintain one obvious action.


### REF-037 - Report a bug

**Capture:** 639x776.  
**Purpose:** collect a concise issue report.

**Visual read**

- Medium white bottom sheet over dimmed background.
- Bold `Report a bug` heading and helper copy.
- `What went wrong?` label above a large textarea.
- Full-width purple `Submit report` CTA.
- Small note at bottom explains prototype limitations in the demo.

**1:1 requirements**

- Preserve one-textarea simplicity at launch unless screenshot attachment is explicitly added.
- Real implementation must deliver a ticket; visual success state should stay compact.


### REF-038 - Brand Desk

**Capture:** 639x776.  
**Purpose:** brand performance overview and creator discovery.

**Visual read**

- Same pale header language as Creator but Brand state selected in demo/staff control.
- `Performance by deal type` appears above a compact All deal types / TikTok Shop / UGC / Meta Ads segment.
- Three small metric cards sit in one row with values such as sales GMV, videos, and ROAS.
- `Brand overview` uses two larger small cards for active campaigns and active creators.
- `Creators to explore` is a simple vertical list with circular portraits, names, compact niche/role text, and right-aligned `View` links.
- Bottom navigation has five evenly spaced brand destinations.

**1:1 requirements**

- Preserve compact summary metrics rather than giant charts.
- Keep creator discovery as list rows, not a carousel of huge profile cards.
- Metric vocabulary must remain deal-type specific.


### REF-039 - Brand Campaigns list

**Capture:** 639x776.  
**Purpose:** manage one listing per category.

**Visual read**

- `Campaigns` title and short explanatory copy.
- Wide purple `All categories filled` status/control near top.
- Category section labels separate TikTok Shop and UGC content.
- Campaign cards use soft category-tinted strips/headers while the main body remains white.
- Each card shows title, compensation, deliverable summary, applicant count/metadata, and `Manage` action.
- Cards are vertically stacked with modest spacing.

**1:1 requirements**

- Preserve category grouping and one-card-per-category clarity.
- Keep category tint subtle.
- Do not create dense enterprise table UI on mobile.


### REF-040 - Brand TikTok Shop campaign summary sheet

**Capture:** 639x776.  
**Purpose:** quick manage view for one Shop listing.

**Visual read**

- White bottom sheet over dimmed Campaigns page.
- Small category label, large title, bold compensation.
- Three compact summary tiles show key campaign counts/states.
- Deliverables summary card follows.
- Bottom has two actions: neutral `Edit listing`, purple `See applicants`.

**1:1 requirements**

- Preserve two-action footer with applicants as primary.
- Keep summary tiles compact and equal width.


### REF-041 - Brand Applicants review

**Capture:** 639x776.  
**Purpose:** filter and inspect applicants for a campaign.

**Visual read**

- `Applicants` page visible behind a white campaign sheet in this capture.
- Search field and compact category/status filters live near top of Applicants page.
- Campaign summary sheet repeats title, compensation, three summary tiles, and deliverables.
- `See applicants` remains primary purple action.

**1:1 requirements**

- Applicant filtering stays compact and deliberately spaced below search.
- Preserve campaign context when entering applicant review.
- Avoid oversized dark pill filters that were previously rejected.


### REF-042 - Brand view of creator profile

**Capture:** 639x776.  
**Purpose:** professional due-diligence view of a creator.

**Visual read**

- White full-height sheet.
- Creator circular portrait, name, handle, niches/traits and concise descriptor at top.
- `Creator intro` paragraph follows.
- Creative Signature chips sit below.
- `Performance snapshot` is a row of three compact numeric tiles.
- Featured accounts are stacked cards/rows with platform labels, verification state, and relevant sample connected metrics.
- Information density is higher than friend profile, but visual language is the same.

**1:1 requirements**

- Preserve clear separation between identity, signature, performance, and accounts.
- Never expose private unconsented account data.
- Keep professional view richer than Friend view without becoming a spreadsheet.


### REF-043 - Brand Contracts list

**Capture:** 639x776.  
**Purpose:** templates/contracts and money-status entry point.

**Visual read**

- `Contracts` large title with one-line helper.
- Several white template cards stacked vertically, each with a small category label, bold contract name, brief subtitle/amount metadata, and right-side `Edit` action.
- Different campaign types remain visible through category chips/colors.
- Contracts selected in bottom nav.

**1:1 requirements**

- Preserve simple template/list-card approach.
- Real payout obligations may appear in this area but do not turn the main list into accounting software.


### REF-044 - Brand contract template editor

**Capture:** 639x776.  
**Purpose:** edit and send a generated contract.

**Visual read**

- White sheet over dimmed Contracts screen.
- Small category chip and `TikTok Shop partnership` title.
- `Terms` section presents key fields as compact horizontal rows with label left and value input/control right.
- Values include Flat fee, Commission, Videos, Term.
- Larger textarea `Anything else the creator should know` follows.
- `Send to` creator/campaign picker appears below.
- Primary action continues below the crop.

**1:1 requirements**

- Preserve short under-a-minute contract editing feel.
- Key terms should be quickly scannable.
- Formal contract rendering/signing can be richer behind this editor but should not make this setup screen feel legalistic and heavy.


### REF-045 - Brand campaign Inbox

**Capture:** 639x776.  
**Purpose:** find shared campaign rooms and private creator conversations.

**Visual read**

- `Inbox` large title and helper text.
- Conversations grouped visibly by campaign category: TikTok Shop, UGC, Meta Ads.
- Each campaign section contains a campaign room row and creator conversation row(s).
- Rows show colored/brand/avatar marks, title/name, message preview, and tiny time/unread metadata.
- Hierarchy makes campaign boundary obvious before individual chat.

**1:1 requirements**

- Preserve grouping by campaign.
- Do not mix all creator DMs from all campaigns into one flat list.
- Category mark must remain visible.


### REF-046 - Brand one-to-one conversation inside campaign context

**Capture:** 639x776.  
**Purpose:** private campaign-scoped creator chat.

**Visual read**

- Full white conversation surface with a compact header containing back control, creator name, campaign context, and `Creator view` demo/staff affordance at right.
- A muted system message identifies campaign membership before the first message.
- Outgoing brand message appears as a purple bubble on the right.
- Bottom composer is a rounded low field plus circular purple send button.
- Most of the screen is uncluttered white space.

**1:1 requirements**

- Keep private conversation visually focused on chat.
- Analytics and payout controls stay outside the thread.
- Regular users do not get demo `Creator view` switching.


### REF-047 - Brand Edit company profile, top

**Capture:** 639x776.  
**Purpose:** edit company identity.

**Visual read**

- White sheet with `Edit company profile` title.
- Company logo row mirrors creator avatar-edit anatomy: circular/brand mark preview, helper copy, compact Upload button.
- `Company details` fields stack vertically: Brand name, Cosign username, Email, Phone number, Password.
- Purple full-width `Save company profile` button anchors lower edge.

**1:1 requirements**

- Keep creator and brand settings visually related.
- Use one logo edit control only.


### REF-048 - Brand settings, business and controls

**Capture:** 639x776.  
**Purpose:** lower brand settings area.

**Visual read**

- Upper capture continues business/campaign-preference content.
- `Settings` list mirrors creator settings language.
- Team members, Billing & plan, Funding card, Push notifications, Appearance, Contact support, Report a bug, Prototype report inbox, Replay first-time setup, Log out.
- Right-aligned switches/segments keep rows compact.
- Purple Save button at bottom.

**1:1 requirements**

- Preserve parity with creator settings.
- Production can remove prototype-only rows.
- Funding/billing rows remain even if current state is free/no subscription because they lead to real money setup/status when available.


### REF-049 - Role choice, alternate capture

**Capture:** 1280x720.  
**Purpose:** duplicate state used before brand onboarding.

**Visual read**

- Same composition as REF-003 with Creator and Brand cards, narrow centered column, and purple Continue CTA.
- This capture confirms the role-choice visual is shared and should not diverge between creator and brand entry routes.

**1:1 requirements**

- Use one shared role-choice component if role choice remains in the production flow.
- It must route into separate role-specific signup screens and data models.


### REF-050 - Brand path appearance choice

**Capture:** 1280x720.  
**Purpose:** theme selection while entering Brand onboarding.

**Visual read**

- Same logo tile, glow, centered title, two mini previews, and purple Continue CTA as Creator theme selection.
- Confirms appearance selection is visually shared between roles.

**1:1 requirements**

- Reuse one shared visual component.
- Only subsequent onboarding content diverges by role.


### REF-051 - Brand setup, top

**Capture:** 1280x720.  
**Purpose:** first brand-specific onboarding form.

**Visual read**

- Narrow centered form column with step/progress copy.
- Bold `Tell us about your brand` heading.
- Brand/company name, Work email, Website fields stack vertically.
- Years-in-business choices begin below in compact grid.
- Same white input/radius system as Creator onboarding.

**1:1 requirements**

- Preserve shared onboarding component system across roles.
- Brand copy and fields must remain role-specific.


### REF-052 - Brand setup, lower business profile

**Capture:** 1280x720.  
**Purpose:** continue brand identity setup.

**Visual read**

- Years-in-business choice grid continues at top.
- Industry/focus is a vertical list of selectable rows/cards.
- `About the brand` optional textarea sits above a wide purple Continue button.
- Selection uses purple indicator and light lavender fill.

**1:1 requirements**

- Preserve compact industry selection rather than a multi-select dropdown hidden behind another sheet.
- Keep optional About visually secondary.


### REF-053 - Brand campaign type and goal onboarding

**Capture:** 1280x720.  
**Purpose:** tell Cosign what creator work the brand needs.

**Visual read**

- Bold question `What kind of creator work do you need?`.
- Three checkbox-style options in a simple vertical list: TikTok Shop, UGC, Meta Ads.
- Optional success-goal textarea below.
- Helper copy explains this can change later.
- Purple `Create brand workspace` CTA at bottom.

**1:1 requirements**

- Preserve simple three-option list.
- Do not overcomplicate with dozens of campaign configuration fields during onboarding.


### REF-054 - Brand setup complete / Brand Desk state

**Capture:** 1280x720 showing the in-app surface centered in the larger capture.  
**Purpose:** post-onboarding landing.

**Visual read**

- Brand Desk composition matches REF-038 with compact type performance cards, brand overview, and creators to explore.
- Bottom brand navigation is visible immediately.

**1:1 requirements**

- Production must land at Brand Desk after successful setup.
- Production new account data stays empty/truthful even though this screenshot contains seeded demo content.


### REF-055 - Brand TikTok Shop editor, product photos

**Capture:** 1280x720 crop of a tall editor sheet.  
**Purpose:** type-specific Shop media setup.

**Visual read**

- White `Edit campaign` sheet with top close control.
- Horizontal type tabs/chips near top show TikTok Shop selected, UGC and Meta Ads available.
- `Product photos` section is a large bordered white media area with multiple vertical image placeholders/thumbnails.
- Small instructional/quality copy sits around the media controls.
- Standard campaign fields continue below.

**1:1 requirements**

- Product-photo section exists only for TikTok Shop.
- Preserve multi-image visual gallery rather than a generic file list.
- Native editor must keep reordering/replacing/removing understandable without changing the overall composition.


### REF-056 - Brand TikTok Shop editor, brief and examples

**Capture:** 1280x720 crop of lower editor.  
**Purpose:** brief/reference-video section.

**Visual read**

- Light/white editor with compact helper copy.
- `Video examples` section contains three repeated example groups.
- Each example group uses simple rounded URL/text fields such as what the creator should notice and video/link input.
- Large full-width purple `Save campaign changes` CTA anchors bottom.

**1:1 requirements**

- Preserve repeated three-example pattern.
- Keep example entry clean and text-oriented.
- CTA remains full width and strongly purple.


### REF-057 - Brand UGC campaign summary sheet

**Capture:** 1280x720.  
**Purpose:** quick summary/manage state for UGC.

**Visual read**

- Same sheet scaffold as Shop summary.
- `Everyday Hydration Routine` and compensation line are prominent.
- Three compact summary tiles sit below title.
- Deliverables card describes videos/campaign length.
- Footer actions are neutral Edit listing and purple See applicants.

**1:1 requirements**

- Preserve cross-category summary consistency.
- UGC should not show Shop product imagery.


### REF-058 - Brand UGC campaign editor

**Capture:** 1280x720.  
**Purpose:** edit UGC listing fields.

**Visual read**

- White full-height/tall editor sheet.
- Type chips at top with UGC selected dark.
- Fields stack in a single column: campaign/product name, payment terms, flat payout, deliverables, required platform/account, campaign duration, revision rounds, and more below.
- Inputs use identical white rounded field grammar.

**1:1 requirements**

- Preserve single-column form and type tabs.
- Do not add product-photo gallery here.
- Keep labels concise and visible above values.


### REF-059 - Brand UGC brief and examples

**Capture:** 1280x720.  
**Purpose:** lower UGC editor state.

**Visual read**

- Same repeated `Video examples` anatomy as Shop.
- Three example groups, simple fields, lots of white space.
- Purple save CTA spans nearly entire editor width.

**1:1 requirements**

- Use the same shared examples component across deal types.
- Do not introduce a separate UGC-only visual pattern.


### REF-060 - Brand Meta Ads campaign summary sheet

**Capture:** 1280x720.  
**Purpose:** quick manage state for Meta Ads.

**Visual read**

- Same campaign sheet scaffold.
- `Glow Serum Paid Creative` and flat-fee line are prominent.
- Three compact summary tiles below title.
- Deliverables card describes creative concepts/video usage window.
- Neutral Edit listing and purple See applicants at bottom.

**1:1 requirements**

- Preserve same management shell as Shop/UGC.
- Meta Ads distinction comes from label/content, not a different layout.


### REF-061 - Brand Meta Ads campaign editor

**Capture:** 1280x720.  
**Purpose:** edit Meta Ads listing fields.

**Visual read**

- Type selector at top with Meta Ads selected dark.
- Single-column fields include campaign/product name, payment terms, flat payout, deliverables, required platform/account, planned Meta ad budget, duration/usage, and related fields.
- Input system matches UGC editor.

**1:1 requirements**

- Preserve shared editor shell and Meta-specific fields.
- Do not add Shop media controls.
- Keep ad-specific terms visible without turning into Ads Manager UI.


### REF-062 - Brand Meta Ads brief and examples

**Capture:** 1280x720.  
**Purpose:** lower Meta editor.

**Visual read**

- Same three repeated example sections used across campaign types.
- Minimal white field treatment.
- Full-width purple Save campaign changes CTA at bottom.

**1:1 requirements**

- Maintain component parity with Shop and UGC example sections.


### REF-063 - Creator onboarding, add another account expanded

**Capture:** 1280x720.  
**Purpose:** show multi-account onboarding state.

**Visual read**

- `Tell us about you` form remains in place.
- Existing four public account rows stay visible.
- Activating `I have another account` reveals an extra row beneath, with platform selector on left and handle/input on right.
- No modal or navigation change.

**1:1 requirements**

- Add-account expansion happens inline.
- Preserve existing fields and scroll position.
- During first setup, enforce the documented per-platform limit without changing visual grammar.


### REF-064 - Creator onboarding niches and signature

**Capture:** 1280x720.  
**Purpose:** identity-style selection during onboarding.

**Visual read**

- Two-column grids of white rounded selectable cards/chips.
- Selected items use pale lavender background and purple check indicator.
- A thin purple progress/count line separates niche selection from Creative Signature.
- Continue button is wide and purple at bottom.

**1:1 requirements**

- Preserve the same selection component later in Edit profile.
- Keep limits visible but quiet.


### REF-065 - Creator onboarding work samples

**Capture:** 1280x720.  
**Purpose:** choose 3-6 representative work items/formats.

**Visual read**

- Bold `Add your work` heading with helper copy.
- `Your reel` subheading and a small progress/count indicator at right.
- Six large selectable cards arranged two columns by three rows.
- Cards use tiny purple icons, bold format names, and short muted descriptions.
- Selected cards gain lavender fill/purple border/check state.

**1:1 requirements**

- Preserve 2-column card-grid feel where width allows.
- Production cards may represent actual uploaded/linked work rather than only format placeholders, but should retain this visual density and selection language.


### REF-066 - Creator setup complete / Desk state

**Capture:** 1280x720 with in-app surface centered.  
**Purpose:** first landing after creator setup.

**Visual read**

- Same Creator Desk as REF-002 with greeting, money hero, small win, open posting, and six-tab navigation.
- Confirms onboarding finishes directly into the main app rather than another success splash.

**1:1 requirements**

- Production should transition into Desk with real empty-state data where appropriate.
- Do not add an extra congratulations page unless explicitly approved.


### REF-067 - Creator Desk after setup, alternate capture

**Capture:** 639x776.  
**Purpose:** parity confirmation for populated Desk after onboarding.

**Visual read**

- Same hierarchy as REF-002.
- Confirms header, greeting, hero, small win, open postings, and bottom nav proportions.

**1:1 requirements**

- Treat REF-002 and REF-067 as paired gold references for Desk spacing.
- If they differ slightly because of capture state, prefer the common hierarchy and newer founder rules.


### REF-068 - Creator Board after setup, alternate capture

**Capture:** 639x776.  
**Purpose:** parity confirmation for campaign discovery.

**Visual read**

- Same search, Browse campaigns heading, compact category filters, stacked campaign cards, and Board-selected bottom nav as REF-004.
- Confirms consistent campaign card anatomy across post-onboarding state.

**1:1 requirements**

- Use REF-004 and REF-068 together for card spacing and filter proportions.


### REF-069 - TikTok Shop product gallery and pre-apply detail, alternate

**Capture:** 639x776.  
**Purpose:** emphasize brand-supplied product images before Apply.

**Visual read**

- White campaign sheet with brand row and Shop category chip.
- Three product images are large enough to inspect and sit directly beneath the campaign title.
- Compensation/deliverables card follows immediately.
- The sheet continues downward toward application content.

**1:1 requirements**

- Brand-supplied Shop photos must be visible before Apply.
- Preserve image prominence relative to text.
- Do not reduce product media to tiny thumbnails in production.


### REF-070 - Brand settings controls, alternate capture

**Capture:** 639x776.  
**Purpose:** parity confirmation for lower brand settings.

**Visual read**

- Same slim list rows as REF-048.
- Team members, Billing & plan, Funding card, Push notifications, Appearance, Contact support, Report a bug, Prototype report inbox, Replay first-time setup, Log out.
- Purple Save company profile button at bottom.

**1:1 requirements**

- Use with REF-048 as paired reference.
- Remove demo-only rows in production without restructuring the remaining list.


### REF-071 - Brand Billing & plan, no subscription

**Capture:** 639x776.  
**Purpose:** show current free-launch billing state.

**Visual read**

- Small white bottom sheet over dimmed Inbox/settings background.
- Bold `Billing & plan` heading.
- One plain white information card states `No subscription is active` with short explanatory copy.
- No pricing table, upsell banner, or plan carousel.

**1:1 requirements**

- Preserve the intentionally simple free-launch state.
- Do not invent subscription pricing or a paywall before a founder decision.

## 5. Cross-screen visual consistency matrix

### 5.1 Shared creator and brand chrome

The creator and brand workspaces should feel like two modes of one product, not two separately designed apps.

Shared:

- Cosign wordmark placement
- pale lavender/light header language
- notification/profile placement
- white rounded card vocabulary
- purple primary CTA
- page title typography
- bottom navigation style
- sheet style
- settings row style
- profile editor style
- search field style
- compact segmented controls

Different:

- navigation destinations
- metrics and campaign vocabulary
- creator identity versus company identity
- role-specific actions
- category-specific campaign fields

### 5.2 Creator screen family

Creator screens should preserve this hierarchy:

1. personal greeting/identity where relevant
2. immediate next action
3. campaign/work information
4. progression/reputation
5. community/training secondary systems

Creator pages must never become overly enterprise or spreadsheet-like.

### 5.3 Brand screen family

Brand screens should preserve this hierarchy:

1. what needs attention
2. campaign context
3. creator/applicant context
4. contract/payment state
5. analytics appropriate to the deal type

Brand pages must be as polished as creator pages. Do not leave brand UI looking like a secondary admin panel.

## 6. Native iOS translation rules

### 6.1 Browser framing must not be copied

The onboarding screenshots show a narrow centered web column in a 1280x720 capture. On iPhone:

- use the full safe-area width
- preserve the same relative column width with 24 to 32 pt side padding
- keep vertical whitespace and calm composition
- do not add fake desktop gutters

The in-app 639x776 captures similarly reflect prototype/browser geometry. Recreate the content hierarchy, not the captured outer frame.

### 6.2 Safe areas and scrolling

- Header must never cover scroll content.
- Bottom navigation must never cover final card/button.
- Keyboard must not hide current input or terminal CTA.
- Sheets must remain dismissible.
- When content is long, use a scroll view with stable section spacing rather than scaling text down.

### 6.3 Dynamic Type

At larger text sizes:

- allow cards to grow vertically
- wrap labels rather than shrinking below accessibility targets
- permit navigation adaptations approved by the product spec if six creator destinations become impossible to read
- do not truncate financial/legal state labels that change meaning

### 6.4 Dark mode

The single dark onboarding reference defines the mood. Apply the same principles to the full app:

- near-black canvas
- elevated charcoal surfaces
- purple remains saturated
- white/off-white primary text
- gray secondary text with sufficient contrast
- category colors remain recognizable
- shadows may become borders/highlights instead of black drop shadows

Do not simply invert images or colors.

## 7. Web translation rules

The website should use the same tokens and component DNA while taking advantage of desktop width.

- Do not scale mobile cards to 1400 px width.
- Use sensible max-width containers.
- Keep purple CTA, card radius, type hierarchy, and soft lavender canvas.
- Auth/onboarding can retain the narrow centered column almost directly from the landscape references.
- Authenticated brand web may use multi-column layouts where it improves work, but card styling and campaign/category hierarchy must remain recognizably Cosign.
- Public website can be more editorial, but it must not introduce a disconnected visual brand.

## 8. Prohibited design drift

An implementation fails parity review if it does any of the following without explicit founder approval:

- replaces lavender with a different brand color
- replaces the wordmark/logo family
- turns every card into a high-shadow floating tile
- turns every button into the same raised bubble
- converts mobile lists into dense tables
- changes bottom navigation destinations
- removes Creator Circles, rank, credits, quests, wallet, Training, or other approved destinations because they are difficult
- adds large illustrations not present in the references
- adds gradients across whole pages where the screenshot uses a flat pale background
- hides TikTok Shop/UGC/Meta distinction
- uses category words as fake brand logos
- makes brand UI visibly less polished than creator UI
- turns chat into a dashboard
- turns Office into a generic settings screen
- turns Board into an infinite social video feed
- turns campaign detail into a generic ecommerce PDP
- replaces profile selection cards with unstructured tag-entry by default
- invents sample metrics in production to make screens look fuller

## 9. Founder-overrides that intentionally differ from screenshots

These are not parity failures because later product decisions supersede the demo captures:

- The old appearance-choice screenshots (`REF-005`, `REF-006`, and `REF-050`) are historical references, not onboarding screens. Under `APP-052`, onboarding and the public demo follow the device unless a signed-in account has a saved preference; appearance controls exist only in signed-in Settings (`SH-004`).
- Regular Creator/Brand users do not receive the public role switch shown in the prototype header. It is staff/demo-only.
- Production accounts do not show `SAMPLE` badges or seeded fictional data.
- Creator and Brand signup are separate role-specific flows even if the role-choice reference is visually reused as a router.
- Real authentication replaces local demo buttons.
- Real contracts, messaging, analytics, payments, support, and notifications replace prototype-local state.
- Training stays locked until content exists.
- Demo-only `Prototype report inbox` and replay controls do not belong in ordinary production settings.
- Billing remains a simple no-subscription state until pricing is actually decided.
- Final website polish, per founder request: bring the web visual language a little closer to the iOS app while retaining a clean desktop-first web layout. Defer implementation until the functional product work and acceptance checks are complete.

## 10. Acceptance checklist for every screen

A screen cannot be marked visual-parity complete until all are true:

- [ ] exact reference screenshot identified
- [ ] side-by-side comparison performed
- [ ] section order matches
- [ ] dominant element scale matches
- [ ] outer spacing matches the native translation rule
- [ ] card radii feel equivalent
- [ ] CTA size and shape match
- [ ] typography weight hierarchy matches
- [ ] primary/secondary text contrast matches
- [ ] purple/lavender usage matches
- [ ] category identity matches
- [ ] icon weight and size are consistent
- [ ] avatar/logo shape is correct
- [ ] bottom navigation/header composition matches where applicable
- [ ] sheet presentation matches where applicable
- [ ] light mode reviewed
- [ ] dark mode reviewed or deliberately pending if no dark reference exists yet
- [ ] Dynamic Type checked
- [ ] VoiceOver labels checked
- [ ] keyboard/safe area checked
- [ ] no overlap on scroll
- [ ] no demo-only control leaked into production
- [ ] no founder-approved feature removed
- [ ] implementation screenshot captured for review

## 11. Reference file inventory

All gold images are stored under:

`design-reference/screenshots/`

Do not edit, recompress, crop, rename, or overwrite these files. If a later founder screenshot supersedes one, add the new image and explicitly mark the old reference superseded in this document and `02_BUILD_DECISIONS.md` where behavior also changes.
