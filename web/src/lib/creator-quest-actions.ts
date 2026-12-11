export type QuestActionReadiness = {
  board: boolean;
  community: boolean;
  deals: boolean;
  tiktokPerformance: boolean;
  youtubeDailyPosts: boolean;
  youtubePerformance?: boolean;
  instagramPerformance?: boolean;
};

export function creatorQuestAction(taskKey: string, ready: QuestActionReadiness): { href: string; label: string } | null {
  if (taskKey === "profile_publish") return { href: "/app/creator/profile/edit", label: "Edit profile" };
  if ((taskKey === "campaign_application" || taskKey === "campaign_applications") && ready.board) return { href: "/board", label: "Browse campaigns" };
  if ((taskKey === "approved_deliverable" || taskKey === "approved_deliverables" || taskKey === "distinct_brand_replies") && ready.deals) return { href: "/deals", label: "View deals" };
  if (taskKey === "public_youtube_posts" && ready.youtubeDailyPosts) return {
    href: "/app/creator/office/performance", label: "Refresh YouTube uploads",
  };
  if (taskKey === "public_posts" && (ready.tiktokPerformance || ready.youtubeDailyPosts)) return {
    href: "/app/creator/office/performance",
    label: ready.tiktokPerformance && ready.youtubeDailyPosts ? "Refresh post data"
      : ready.youtubeDailyPosts ? "Refresh YouTube uploads" : "Refresh TikTok data",
  };
  if (taskKey === "metric_refresh" && (ready.tiktokPerformance || ready.youtubeDailyPosts || ready.youtubePerformance || ready.instagramPerformance)) return {
    href: "/app/creator/office/performance",
    label: "Refresh metrics",
  };
  return null;
}
