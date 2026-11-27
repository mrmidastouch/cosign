export type CreatorBoardCampaignVersion = {
  campaign_id: string;
  published_version: number;
};

/** Do not imply a Creator has no application before the owner-scoped read. */
export function creatorBoardPendingStatus(check: boolean, confirmed: boolean, failed: boolean): string | null {
  if (!check || confirmed) return null;
  return failed ? "Application status unavailable" : "Checking application status…";
}

/** Private application states belong only to the Creator authenticated by the route. */
export function creatorBoardStatusOwnerMatches(
  expectedOwnerId: string | null | undefined,
  browserOwnerId: string | null | undefined,
): boolean {
  return Boolean(expectedOwnerId && browserOwnerId
    && expectedOwnerId.trim().toLowerCase() === browserOwnerId.trim().toLowerCase());
}

/** Tracks which application-status read is newest for each published brief. */
export class CreatorBoardApplicationStatusReads {
  private sequence = 0;
  private latestByCampaign = new Map<string, number>();

  begin(campaigns: CreatorBoardCampaignVersion[]): number {
    const request = ++this.sequence;
    for (const campaign of campaigns) {
      this.latestByCampaign.set(this.key(campaign), request);
    }
    return request;
  }

  isLatest(request: number, campaign: CreatorBoardCampaignVersion): boolean {
    return this.latestByCampaign.get(this.key(campaign)) === request;
  }

  invalidate(): void {
    this.sequence++;
    this.latestByCampaign.clear();
  }

  private key(campaign: CreatorBoardCampaignVersion): string {
    return `${campaign.campaign_id.toLowerCase()}:${campaign.published_version}`;
  }
}
