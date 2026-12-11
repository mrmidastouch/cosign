# COSIGN REDESIGN REFERENCE INDEX

Date: 2026-10-16

This file maps the generated redesign mockups to their intended use during implementation.

## Core written references
- `/mnt/data/COSIGN_REWORK_ANALYSIS_V2.md`
- `/mnt/data/COSIGN_GOAL_COMMAND_V2.md`
- `/mnt/data/COSIGN_REDESIGN_REFERENCE_INDEX.md`

## Generated redesign mockups

The original generated-image paths below were supplied with the brief. The same images are included in this checkout under `ui/`:

| Mockup | Local file | Use |
|---|---|---|
| Creator Desk anchor | `ChatGPT Image Oct 16, 2026, 05_58_37 PM-1.png` | Light iOS workspace system, six-tab Creator navigation |
| Welcome / role choice | `ChatGPT Image Oct 16, 2026, 05_58_37 PM-2.png` | Onboarding narrative and role cards |
| Creator setup step | `ChatGPT Image Oct 16, 2026, 05_58_38 PM-3.png` | Form shell and selection controls |
| Creator Board | `ChatGPT Image Oct 16, 2026, 05_58_39 PM-4.png` | Opportunity list and category filters |
| Creator Office | `ChatGPT Image Oct 16, 2026, 05_58_39 PM-5.png` | Profile and progression hierarchy |
| Brand Desk | `ChatGPT Image Oct 16, 2026, 05_58_40 PM-6.png` | Brand workspace and five-tab navigation |
| Public home | `ChatGPT Image Oct 16, 2026, 05_58_41 PM-7.png` | Dark-led marketing direction |
| Creator web dashboard | `ChatGPT Image Oct 16, 2026, 05_58_42 PM-8.png` | Desktop Creator workspace |
| Brand web dashboard | `ChatGPT Image Oct 16, 2026, 05_58_43 PM-9.png`, `ChatGPT Image Oct 16, 2026, 05_58_43 PM-10.png` | Two supplied variants of the desktop Brand workspace |

Use these repository-local files if the original `/mnt/data` paths are unavailable.

### Mobile / iOS
1. **Creator Desk anchor**  
   Use this as the primary visual anchor for the light iOS redesign system.  
   Path: `/mnt/data/ghostwriter_images/generated/a_vertical_smartphone_ui_mockup_iphone_like_with_1.png`

2. **Onboarding welcome / role selection**  
   Reference for the redesigned intro tone, role selection, and premium onboarding feel.  
   Path: `/mnt/data/ghostwriter_images/generated/a_clean_modern_iphone_style_app_onboarding_splash_2_batch_1.png`

3. **Creator onboarding setup step**  
   Reference for the multi-step form shell and creator profile setup UI.  
   Path: `/mnt/data/ghostwriter_images/generated/a_clean_modern_ios_style_app_onboarding_screen_in_3_batch_2.png`

4. **Creator Board**  
   Reference for the opportunities feed and category/filter treatment.  
   Path: `/mnt/data/ghostwriter_images/generated/a_clean_mobile_app_ui_screenshot_mockup_a_tall_po_4_batch_3.png`

5. **Creator Office**  
   Reference for profile/progression/account-space treatment.  
   Path: `/mnt/data/ghostwriter_images/generated/a_clean_modern_ios_app_ui_mockup_portrait_smartph_5_batch_4.png`

6. **Brand Desk**  
   Reference for the Brand-side mobile workspace and five-tab navigation.  
   Path: `/mnt/data/ghostwriter_images/generated/a_clean_iphone_app_ui_screenshot_graphic_modern_p_6_batch_5.png`

### Web / desktop
7. **Public home page**  
   Reference for the premium public website redesign direction and marketing hero language.  
   Path: `/mnt/data/ghostwriter_images/generated/wide_high_resolution_dark_ui_web_hero_landing_page_7_batch_6.png`

8. **Creator workspace dashboard**  
   Reference for the redesigned desktop Creator workspace.  
   Path: `/mnt/data/ghostwriter_images/generated/a_wide_clean_modern_pastel_purple_white_saas_da_8_batch_7.png`

9. **Brand workspace dashboard**  
   Reference for the redesigned desktop Brand workspace.  
   Path: `/mnt/data/ghostwriter_images/generated/a_clean_modern_ui_dashboard_screenshot_mockup_i_10.png`

## Suggested implementation priority
1. Onboarding welcome / role selection
2. Creator onboarding setup shell
3. Creator Desk / workspace shell
4. Brand Desk / workspace shell
5. Creator Board
6. Creator Office
7. Creator desktop dashboard
8. Brand desktop dashboard
9. Public home page

## How to use these references
- Treat them as directional targets, not pixel-perfect locked comps.
- Preserve the actual product logic and navigation requirements from the docs.
- Use the Creator Desk anchor as the main iOS style source.
- Use the desktop Creator and Brand dashboards to guide the web app redesign.
- Use the home page concept to guide the public marketing site.



## Execution note
- Recommended: assign these references to parallel subagents by surface area (onboarding, creator iOS, brand iOS, creator web, brand web, public website, QA).
- Keep one coordinating agent responsible for consistency and merge decisions.
