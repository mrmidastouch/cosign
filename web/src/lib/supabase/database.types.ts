// Generated from the connected Cosign Supabase project on 2026-09-25.
// Regenerate after a migration; do not edit table or RPC signatures by hand.
export type Json =
  | string
  | number
  | boolean
  | null
  | { [key: string]: Json | undefined }
  | Json[]

type BrandOwnershipTransferRow = {
  status: string
  workspace_id: string
  previous_owner_user_id: string
  new_owner_user_id: string
  previous_owner_version: number
  new_owner_version: number
}

export type Database = {
  // Allows to automatically instantiate createClient with right options
  // instead of createClient<Database, { PostgrestVersion: 'XX' }>(URL, KEY)
  __InternalSupabase: {
    PostgrestVersion: "14.5"
  }
  public: {
    Tables: {
      application_account_selections: {
        Row: {
          application_id: string
          connection_id: string
          creator_user_id: string
          position: number
        }
        Insert: {
          application_id: string
          connection_id: string
          creator_user_id: string
          position: number
        }
        Update: {
          application_id?: string
          connection_id?: string
          creator_user_id?: string
          position?: number
        }
        Relationships: [
          {
            foreignKeyName: "application_account_selections_application_fk"
            columns: ["application_id", "creator_user_id"]
            isOneToOne: false
            referencedRelation: "campaign_applications"
            referencedColumns: ["id", "creator_user_id"]
          },
          {
            foreignKeyName: "application_account_selections_connection_fk"
            columns: ["connection_id", "creator_user_id"]
            isOneToOne: false
            referencedRelation: "creator_social_connections"
            referencedColumns: ["id", "creator_user_id"]
          },
        ]
      }
      audit_events: {
        Row: {
          action: string
          actor_user_id: string | null
          details: Json
          id: number
          occurred_at: string
          request_id: string | null
          subject_id: string
          subject_type: string
        }
        Insert: {
          action: string
          actor_user_id?: string | null
          details?: Json
          id?: never
          occurred_at?: string
          request_id?: string | null
          subject_id: string
          subject_type: string
        }
        Update: {
          action?: string
          actor_user_id?: string | null
          details?: Json
          id?: never
          occurred_at?: string
          request_id?: string | null
          subject_id?: string
          subject_type?: string
        }
        Relationships: []
      }
      brand_memberships: {
        Row: {
          created_at: string
          revoked_at: string | null
          role: string
          user_id: string
          workspace_id: string
        }
        Insert: {
          created_at?: string
          revoked_at?: string | null
          role: string
          user_id: string
          workspace_id: string
        }
        Update: {
          created_at?: string
          revoked_at?: string | null
          role?: string
          user_id?: string
          workspace_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "brand_memberships_workspace_id_fkey"
            columns: ["workspace_id"]
            isOneToOne: false
            referencedRelation: "brand_workspaces"
            referencedColumns: ["id"]
          },
        ]
      }
      brand_onboarding_drafts: {
        Row: {
          about: string | null
          campaign_types: string[]
          created_at: string
          current_screen: string
          industry: string | null
          logo_path: string | null
          owner_user_id: string
          partnership_goal: string | null
          phone: string | null
          profile_id: string
          profile_kind: Database["public"]["Enums"]["cosign_profile_kind"]
          revision: number
          updated_at: string
          website: string | null
          work_email: string | null
          years_in_business: number | null
        }
        Insert: {
          about?: string | null
          campaign_types?: string[]
          created_at?: string
          current_screen?: string
          industry?: string | null
          logo_path?: string | null
          owner_user_id: string
          partnership_goal?: string | null
          phone?: string | null
          profile_id: string
          profile_kind?: Database["public"]["Enums"]["cosign_profile_kind"]
          revision?: number
          updated_at?: string
          website?: string | null
          work_email?: string | null
          years_in_business?: number | null
        }
        Update: {
          about?: string | null
          campaign_types?: string[]
          created_at?: string
          current_screen?: string
          industry?: string | null
          logo_path?: string | null
          owner_user_id?: string
          partnership_goal?: string | null
          phone?: string | null
          profile_id?: string
          profile_kind?: Database["public"]["Enums"]["cosign_profile_kind"]
          revision?: number
          updated_at?: string
          website?: string | null
          work_email?: string | null
          years_in_business?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "brand_onboarding_drafts_owner_fk"
            columns: ["profile_id", "profile_kind", "owner_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id", "kind", "owner_user_id"]
          },
        ]
      }
      brand_profile_details: {
        Row: {
          about: string | null
          campaign_types: string[]
          created_at: string
          industry: string
          partnership_goal: string | null
          profile_id: string
          website: string | null
          years_in_business: number
        }
        Insert: {
          about?: string | null
          campaign_types: string[]
          created_at?: string
          industry: string
          partnership_goal?: string | null
          profile_id: string
          website?: string | null
          years_in_business: number
        }
        Update: {
          about?: string | null
          campaign_types?: string[]
          created_at?: string
          industry?: string
          partnership_goal?: string | null
          profile_id?: string
          website?: string | null
          years_in_business?: number
        }
        Relationships: [
          {
            foreignKeyName: "brand_profile_details_profile_id_fkey"
            columns: ["profile_id"]
            isOneToOne: true
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      brand_workspaces: {
        Row: {
          contact_email: string | null
          created_at: string
          created_by_user_id: string
          id: string
          profile_id: string
          profile_kind: Database["public"]["Enums"]["cosign_profile_kind"]
          updated_at: string
        }
        Insert: {
          contact_email?: string | null
          created_at?: string
          created_by_user_id: string
          id?: string
          profile_id: string
          profile_kind?: Database["public"]["Enums"]["cosign_profile_kind"]
          updated_at?: string
        }
        Update: {
          contact_email?: string | null
          created_at?: string
          created_by_user_id?: string
          id?: string
          profile_id?: string
          profile_kind?: Database["public"]["Enums"]["cosign_profile_kind"]
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "brand_workspaces_profile_owner_fk"
            columns: ["profile_id", "profile_kind", "created_by_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id", "kind", "owner_user_id"]
          },
        ]
      }
      campaign_applications: {
        Row: {
          campaign_id: string
          campaign_version: number
          creator_profile_id: string
          creator_user_id: string
          id: string
          pitch: string | null
          state: Database["public"]["Enums"]["cosign_application_state"]
          submitted_at: string
          updated_at: string
        }
        Insert: {
          campaign_id: string
          campaign_version: number
          creator_profile_id: string
          creator_user_id: string
          id?: string
          pitch?: string | null
          state?: Database["public"]["Enums"]["cosign_application_state"]
          submitted_at?: string
          updated_at?: string
        }
        Update: {
          campaign_id?: string
          campaign_version?: number
          creator_profile_id?: string
          creator_user_id?: string
          id?: string
          pitch?: string | null
          state?: Database["public"]["Enums"]["cosign_application_state"]
          submitted_at?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "campaign_applications_creator_profile_id_fkey"
            columns: ["creator_profile_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "campaign_applications_creator_user_id_fkey"
            columns: ["creator_user_id"]
            isOneToOne: false
            referencedRelation: "creator_accounts"
            referencedColumns: ["user_id"]
          },
          {
            foreignKeyName: "campaign_applications_version_fk"
            columns: ["campaign_id", "campaign_version"]
            isOneToOne: false
            referencedRelation: "campaign_versions"
            referencedColumns: ["campaign_id", "version"]
          },
        ]
      }
      campaign_examples: {
        Row: {
          campaign_id: string
          note: string | null
          position: number
          reference_url: string | null
          version: number
        }
        Insert: {
          campaign_id: string
          note?: string | null
          position: number
          reference_url?: string | null
          version: number
        }
        Update: {
          campaign_id?: string
          note?: string | null
          position?: number
          reference_url?: string | null
          version?: number
        }
        Relationships: [
          {
            foreignKeyName: "campaign_examples_campaign_id_version_fkey"
            columns: ["campaign_id", "version"]
            isOneToOne: false
            referencedRelation: "campaign_versions"
            referencedColumns: ["campaign_id", "version"]
          },
        ]
      }
      campaign_meta_ads_details: {
        Row: {
          ad_budget_currency_code: string | null
          campaign_id: string
          creative_scope: string | null
          kind: Database["public"]["Enums"]["cosign_campaign_type"]
          planned_ad_budget_minor: number | null
          usage_terms: string | null
          version: number
        }
        Insert: {
          ad_budget_currency_code?: string | null
          campaign_id: string
          creative_scope?: string | null
          kind?: Database["public"]["Enums"]["cosign_campaign_type"]
          planned_ad_budget_minor?: number | null
          usage_terms?: string | null
          version: number
        }
        Update: {
          ad_budget_currency_code?: string | null
          campaign_id?: string
          creative_scope?: string | null
          kind?: Database["public"]["Enums"]["cosign_campaign_type"]
          planned_ad_budget_minor?: number | null
          usage_terms?: string | null
          version?: number
        }
        Relationships: [
          {
            foreignKeyName: "campaign_meta_ads_details_campaign_id_version_kind_fkey"
            columns: ["campaign_id", "version", "kind"]
            isOneToOne: false
            referencedRelation: "campaign_versions"
            referencedColumns: ["campaign_id", "version", "kind"]
          },
        ]
      }
      campaign_outreach_offers: {
        Row: {
          brand_workspace_id: string
          campaign_id: string
          campaign_version: number
          created_at: string
          created_by_user_id: string
          creator_profile_id: string
          creator_user_id: string
          id: string
          initial_message_id: string
          state: Database["public"]["Enums"]["cosign_outreach_offer_state"]
          updated_at: string
        }
        Insert: {
          brand_workspace_id: string
          campaign_id: string
          campaign_version: number
          created_at?: string
          created_by_user_id: string
          creator_profile_id: string
          creator_user_id: string
          id?: string
          initial_message_id: string
          state?: Database["public"]["Enums"]["cosign_outreach_offer_state"]
          updated_at?: string
        }
        Update: {
          brand_workspace_id?: string
          campaign_id?: string
          campaign_version?: number
          created_at?: string
          created_by_user_id?: string
          creator_profile_id?: string
          creator_user_id?: string
          id?: string
          initial_message_id?: string
          state?: Database["public"]["Enums"]["cosign_outreach_offer_state"]
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "campaign_outreach_offer_initial_message_fk"
            columns: ["initial_message_id"]
            isOneToOne: true
            referencedRelation: "deal_private_messages"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "campaign_outreach_offer_version_fk"
            columns: ["campaign_id", "campaign_version"]
            isOneToOne: false
            referencedRelation: "campaign_versions"
            referencedColumns: ["campaign_id", "version"]
          },
          {
            foreignKeyName: "campaign_outreach_offers_brand_workspace_id_fkey"
            columns: ["brand_workspace_id"]
            isOneToOne: false
            referencedRelation: "brand_workspaces"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "campaign_outreach_offers_campaign_id_fkey"
            columns: ["campaign_id"]
            isOneToOne: false
            referencedRelation: "campaigns"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "campaign_outreach_offers_creator_profile_id_fkey"
            columns: ["creator_profile_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "campaign_outreach_offers_creator_user_id_fkey"
            columns: ["creator_user_id"]
            isOneToOne: false
            referencedRelation: "creator_accounts"
            referencedColumns: ["user_id"]
          },
        ]
      }
      campaign_room_messages: {
        Row: {
          body: string
          campaign_id: string
          channel: string
          id: string
          room_id: string
          sender_role: string
          sender_user_id: string
          sent_at: string
        }
        Insert: {
          body: string
          campaign_id: string
          channel: string
          id: string
          room_id: string
          sender_role: string
          sender_user_id: string
          sent_at?: string
        }
        Update: {
          body?: string
          campaign_id?: string
          channel?: string
          id?: string
          room_id?: string
          sender_role?: string
          sender_user_id?: string
          sent_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "campaign_room_messages_campaign_id_fkey"
            columns: ["campaign_id"]
            isOneToOne: false
            referencedRelation: "campaigns"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "campaign_room_messages_room_fk"
            columns: ["room_id", "campaign_id"]
            isOneToOne: false
            referencedRelation: "campaign_rooms"
            referencedColumns: ["id", "campaign_id"]
          },
        ]
      }
      campaign_rooms: {
        Row: {
          campaign_id: string
          created_at: string
          id: string
        }
        Insert: {
          campaign_id: string
          created_at?: string
          id?: string
        }
        Update: {
          campaign_id?: string
          created_at?: string
          id?: string
        }
        Relationships: [
          {
            foreignKeyName: "campaign_rooms_campaign_id_fkey"
            columns: ["campaign_id"]
            isOneToOne: true
            referencedRelation: "campaigns"
            referencedColumns: ["id"]
          },
        ]
      }
      campaign_shop_details: {
        Row: {
          campaign_id: string
          kind: Database["public"]["Enums"]["cosign_campaign_type"]
          product_name: string | null
          product_video_url: string | null
          shop_product_url: string | null
          version: number
        }
        Insert: {
          campaign_id: string
          kind?: Database["public"]["Enums"]["cosign_campaign_type"]
          product_name?: string | null
          product_video_url?: string | null
          shop_product_url?: string | null
          version: number
        }
        Update: {
          campaign_id?: string
          kind?: Database["public"]["Enums"]["cosign_campaign_type"]
          product_name?: string | null
          product_video_url?: string | null
          shop_product_url?: string | null
          version?: number
        }
        Relationships: [
          {
            foreignKeyName: "campaign_shop_details_campaign_id_version_kind_fkey"
            columns: ["campaign_id", "version", "kind"]
            isOneToOne: false
            referencedRelation: "campaign_versions"
            referencedColumns: ["campaign_id", "version", "kind"]
          },
        ]
      }
      campaign_shop_images: {
        Row: {
          campaign_id: string
          position: number
          storage_path: string
          version: number
        }
        Insert: {
          campaign_id: string
          position: number
          storage_path: string
          version: number
        }
        Update: {
          campaign_id?: string
          position?: number
          storage_path?: string
          version?: number
        }
        Relationships: [
          {
            foreignKeyName: "campaign_shop_images_campaign_id_version_fkey"
            columns: ["campaign_id", "version"]
            isOneToOne: false
            referencedRelation: "campaign_shop_details"
            referencedColumns: ["campaign_id", "version"]
          },
        ]
      }
      campaign_shop_media_records: {
        Row: {
          bucket_id: string
          campaign_id: string
          owner_user_id: string
          registration_request_id: string
          storage_path: string
          verified_at: string
        }
        Insert: {
          bucket_id?: string
          campaign_id: string
          owner_user_id: string
          registration_request_id: string
          storage_path: string
          verified_at?: string
        }
        Update: {
          bucket_id?: string
          campaign_id?: string
          owner_user_id?: string
          registration_request_id?: string
          storage_path?: string
          verified_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "campaign_shop_media_records_campaign_id_fkey"
            columns: ["campaign_id"]
            isOneToOne: false
            referencedRelation: "campaigns"
            referencedColumns: ["id"]
          },
        ]
      }
      campaign_ugc_details: {
        Row: {
          campaign_id: string
          kind: Database["public"]["Enums"]["cosign_campaign_type"]
          posting_model: string | null
          required_platform: string | null
          revision_rounds: number | null
          usage_terms: string | null
          version: number
        }
        Insert: {
          campaign_id: string
          kind?: Database["public"]["Enums"]["cosign_campaign_type"]
          posting_model?: string | null
          required_platform?: string | null
          revision_rounds?: number | null
          usage_terms?: string | null
          version: number
        }
        Update: {
          campaign_id?: string
          kind?: Database["public"]["Enums"]["cosign_campaign_type"]
          posting_model?: string | null
          required_platform?: string | null
          revision_rounds?: number | null
          usage_terms?: string | null
          version?: number
        }
        Relationships: [
          {
            foreignKeyName: "campaign_ugc_details_campaign_id_version_kind_fkey"
            columns: ["campaign_id", "version", "kind"]
            isOneToOne: false
            referencedRelation: "campaign_versions"
            referencedColumns: ["campaign_id", "version", "kind"]
          },
        ]
      }
      campaign_versions: {
        Row: {
          account_requirements: string | null
          brief: string | null
          campaign_id: string
          commission_terms: string | null
          created_at: string
          currency_code: string | null
          deliverable_items: Json
          deliverables_summary: string | null
          due_at: string | null
          flat_pay_minor: number | null
          kind: Database["public"]["Enums"]["cosign_campaign_type"]
          product_terms: string | null
          reimbursement_terms: string | null
          requirements: string | null
          rights_summary: string | null
          title: string | null
          version: number
        }
        Insert: {
          account_requirements?: string | null
          brief?: string | null
          campaign_id: string
          commission_terms?: string | null
          created_at?: string
          currency_code?: string | null
          deliverable_items?: Json
          deliverables_summary?: string | null
          due_at?: string | null
          flat_pay_minor?: number | null
          kind: Database["public"]["Enums"]["cosign_campaign_type"]
          product_terms?: string | null
          reimbursement_terms?: string | null
          requirements?: string | null
          rights_summary?: string | null
          title?: string | null
          version: number
        }
        Update: {
          account_requirements?: string | null
          brief?: string | null
          campaign_id?: string
          commission_terms?: string | null
          created_at?: string
          currency_code?: string | null
          deliverable_items?: Json
          deliverables_summary?: string | null
          due_at?: string | null
          flat_pay_minor?: number | null
          kind?: Database["public"]["Enums"]["cosign_campaign_type"]
          product_terms?: string | null
          reimbursement_terms?: string | null
          requirements?: string | null
          rights_summary?: string | null
          title?: string | null
          version?: number
        }
        Relationships: [
          {
            foreignKeyName: "campaign_versions_kind_fk"
            columns: ["campaign_id", "kind"]
            isOneToOne: false
            referencedRelation: "campaigns"
            referencedColumns: ["id", "kind"]
          },
        ]
      }
      campaigns: {
        Row: {
          application_intake: Database["public"]["Enums"]["cosign_application_intake"]
          applications_close_at: string | null
          brand_workspace_id: string
          capacity: number | null
          create_request_id: string
          created_at: string
          created_by_user_id: string
          id: string
          kind: Database["public"]["Enums"]["cosign_campaign_type"]
          latest_version: number
          published_at: string | null
          published_version: number | null
          state: Database["public"]["Enums"]["cosign_campaign_state"]
          updated_at: string
          visibility: Database["public"]["Enums"]["cosign_campaign_visibility"]
        }
        Insert: {
          application_intake?: Database["public"]["Enums"]["cosign_application_intake"]
          applications_close_at?: string | null
          brand_workspace_id: string
          capacity?: number | null
          create_request_id: string
          created_at?: string
          created_by_user_id: string
          id?: string
          kind: Database["public"]["Enums"]["cosign_campaign_type"]
          latest_version?: number
          published_at?: string | null
          published_version?: number | null
          state?: Database["public"]["Enums"]["cosign_campaign_state"]
          updated_at?: string
          visibility: Database["public"]["Enums"]["cosign_campaign_visibility"]
        }
        Update: {
          application_intake?: Database["public"]["Enums"]["cosign_application_intake"]
          applications_close_at?: string | null
          brand_workspace_id?: string
          capacity?: number | null
          create_request_id?: string
          created_at?: string
          created_by_user_id?: string
          id?: string
          kind?: Database["public"]["Enums"]["cosign_campaign_type"]
          latest_version?: number
          published_at?: string | null
          published_version?: number | null
          state?: Database["public"]["Enums"]["cosign_campaign_state"]
          updated_at?: string
          visibility?: Database["public"]["Enums"]["cosign_campaign_visibility"]
        }
        Relationships: [
          {
            foreignKeyName: "campaigns_brand_workspace_id_fkey"
            columns: ["brand_workspace_id"]
            isOneToOne: false
            referencedRelation: "brand_workspaces"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "campaigns_published_version_fk"
            columns: ["id", "published_version"]
            isOneToOne: false
            referencedRelation: "campaign_versions"
            referencedColumns: ["campaign_id", "version"]
          },
        ]
      }
      contract_versions: {
        Row: {
          commercial_terms: Json
          created_at: string
          created_by_user_id: string
          deal_id: string
          legal_template_version: string | null
          sent_at: string | null
          signed_at: string | null
          state: Database["public"]["Enums"]["cosign_contract_state"]
          version: number
        }
        Insert: {
          commercial_terms: Json
          created_at?: string
          created_by_user_id: string
          deal_id: string
          legal_template_version?: string | null
          sent_at?: string | null
          signed_at?: string | null
          state?: Database["public"]["Enums"]["cosign_contract_state"]
          version: number
        }
        Update: {
          commercial_terms?: Json
          created_at?: string
          created_by_user_id?: string
          deal_id?: string
          legal_template_version?: string | null
          sent_at?: string | null
          signed_at?: string | null
          state?: Database["public"]["Enums"]["cosign_contract_state"]
          version?: number
        }
        Relationships: [
          {
            foreignKeyName: "contract_versions_deal_id_fkey"
            columns: ["deal_id"]
            isOneToOne: false
            referencedRelation: "deals"
            referencedColumns: ["id"]
          },
        ]
      }
      creator_accounts: {
        Row: {
          created_at: string
          onboarding_state: string
          profile_id: string
          profile_kind: Database["public"]["Enums"]["cosign_profile_kind"]
          time_zone: string
          updated_at: string
          user_id: string
        }
        Insert: {
          created_at?: string
          onboarding_state?: string
          profile_id: string
          profile_kind?: Database["public"]["Enums"]["cosign_profile_kind"]
          time_zone?: string
          updated_at?: string
          user_id: string
        }
        Update: {
          created_at?: string
          onboarding_state?: string
          profile_id?: string
          profile_kind?: Database["public"]["Enums"]["cosign_profile_kind"]
          time_zone?: string
          updated_at?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "creator_accounts_profile_owner_fk"
            columns: ["profile_id", "profile_kind", "user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id", "kind", "owner_user_id"]
          },
        ]
      }
      creator_onboarding_drafts: {
        Row: {
          avatar_path: string | null
          bio: string | null
          campaign_types: string[]
          created_at: string
          creative_signature: string[]
          current_screen: string
          experience: string | null
          niches: string[]
          owner_user_id: string
          profile_id: string
          profile_kind: Database["public"]["Enums"]["cosign_profile_kind"]
          revision: number
          updated_at: string
          work_example_urls: string[]
        }
        Insert: {
          avatar_path?: string | null
          bio?: string | null
          campaign_types?: string[]
          created_at?: string
          creative_signature?: string[]
          current_screen?: string
          experience?: string | null
          niches?: string[]
          owner_user_id: string
          profile_id: string
          profile_kind?: Database["public"]["Enums"]["cosign_profile_kind"]
          revision?: number
          updated_at?: string
          work_example_urls?: string[]
        }
        Update: {
          avatar_path?: string | null
          bio?: string | null
          campaign_types?: string[]
          created_at?: string
          creative_signature?: string[]
          current_screen?: string
          experience?: string | null
          niches?: string[]
          owner_user_id?: string
          profile_id?: string
          profile_kind?: Database["public"]["Enums"]["cosign_profile_kind"]
          revision?: number
          updated_at?: string
          work_example_urls?: string[]
        }
        Relationships: [
          {
            foreignKeyName: "creator_onboarding_drafts_owner_fk"
            columns: ["profile_id", "profile_kind", "owner_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id", "kind", "owner_user_id"]
          },
        ]
      }
      creator_profile_details: {
        Row: {
          campaign_types: string[]
          created_at: string
          creative_signature: string[]
          experience: string
          niches: string[]
          profile_id: string
          work_example_urls: string[]
        }
        Insert: {
          campaign_types: string[]
          created_at?: string
          creative_signature: string[]
          experience: string
          niches: string[]
          profile_id: string
          work_example_urls: string[]
        }
        Update: {
          campaign_types?: string[]
          created_at?: string
          creative_signature?: string[]
          experience?: string
          niches?: string[]
          profile_id?: string
          work_example_urls?: string[]
        }
        Relationships: [
          {
            foreignKeyName: "creator_profile_details_profile_id_fkey"
            columns: ["profile_id"]
            isOneToOne: true
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      creator_social_connections: {
        Row: {
          created_at: string
          creator_user_id: string
          disconnected_at: string | null
          display_handle: string | null
          id: string
          last_synced_at: string | null
          ownership_verified_at: string | null
          platform: Database["public"]["Enums"]["cosign_social_platform"]
          provider_account_id: string | null
          state: Database["public"]["Enums"]["cosign_social_connection_state"]
          updated_at: string
        }
        Insert: {
          created_at?: string
          creator_user_id: string
          disconnected_at?: string | null
          display_handle?: string | null
          id?: string
          last_synced_at?: string | null
          ownership_verified_at?: string | null
          platform: Database["public"]["Enums"]["cosign_social_platform"]
          provider_account_id?: string | null
          state?: Database["public"]["Enums"]["cosign_social_connection_state"]
          updated_at?: string
        }
        Update: {
          created_at?: string
          creator_user_id?: string
          disconnected_at?: string | null
          display_handle?: string | null
          id?: string
          last_synced_at?: string | null
          ownership_verified_at?: string | null
          platform?: Database["public"]["Enums"]["cosign_social_platform"]
          provider_account_id?: string | null
          state?: Database["public"]["Enums"]["cosign_social_connection_state"]
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "creator_social_connections_creator_user_id_fkey"
            columns: ["creator_user_id"]
            isOneToOne: false
            referencedRelation: "creator_accounts"
            referencedColumns: ["user_id"]
          },
        ]
      }
      deal_deliverable_review_events: {
        Row: {
          actor_user_id: string
          deliverable_id: string
          event_type: string
          feedback: string | null
          id: string
          occurred_at: string
          request_id: string
          submission_version: number
        }
        Insert: {
          actor_user_id: string
          deliverable_id: string
          event_type: string
          feedback?: string | null
          id?: string
          occurred_at?: string
          request_id: string
          submission_version: number
        }
        Update: {
          actor_user_id?: string
          deliverable_id?: string
          event_type?: string
          feedback?: string | null
          id?: string
          occurred_at?: string
          request_id?: string
          submission_version?: number
        }
        Relationships: [
          {
            foreignKeyName: "deal_deliverable_review_events_deliverable_id_fkey"
            columns: ["deliverable_id"]
            isOneToOne: false
            referencedRelation: "deal_deliverables"
            referencedColumns: ["id"]
          },
        ]
      }
      deal_deliverable_submissions: {
        Row: {
          deliverable_id: string
          request_id: string
          submitted_at: string
          submitted_by_user_id: string
          url: string
          version: number
        }
        Insert: {
          deliverable_id: string
          request_id: string
          submitted_at?: string
          submitted_by_user_id: string
          url: string
          version: number
        }
        Update: {
          deliverable_id?: string
          request_id?: string
          submitted_at?: string
          submitted_by_user_id?: string
          url?: string
          version?: number
        }
        Relationships: [
          {
            foreignKeyName: "deal_deliverable_submissions_deliverable_id_fkey"
            columns: ["deliverable_id"]
            isOneToOne: false
            referencedRelation: "deal_deliverables"
            referencedColumns: ["id"]
          },
        ]
      }
      deal_deliverables: {
        Row: {
          campaign_item_id: string
          created_at: string
          current_version: number
          deal_id: string
          id: string
          instructions: string | null
          position: number
          review_started_at: string | null
          reviewed_version: number | null
          state: Database["public"]["Enums"]["cosign_deliverable_state"]
          title: string
          updated_at: string
        }
        Insert: {
          campaign_item_id: string
          created_at?: string
          current_version?: number
          deal_id: string
          id?: string
          instructions?: string | null
          position: number
          review_started_at?: string | null
          reviewed_version?: number | null
          state?: Database["public"]["Enums"]["cosign_deliverable_state"]
          title: string
          updated_at?: string
        }
        Update: {
          campaign_item_id?: string
          created_at?: string
          current_version?: number
          deal_id?: string
          id?: string
          instructions?: string | null
          position?: number
          review_started_at?: string | null
          reviewed_version?: number | null
          state?: Database["public"]["Enums"]["cosign_deliverable_state"]
          title?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "deal_deliverables_deal_id_fkey"
            columns: ["deal_id"]
            isOneToOne: false
            referencedRelation: "deals"
            referencedColumns: ["id"]
          },
        ]
      }
      deal_private_messages: {
        Row: {
          body: string
          deal_id: string
          id: string
          sender_user_id: string
          sent_at: string
          thread_id: string
        }
        Insert: {
          body: string
          deal_id: string
          id: string
          sender_user_id: string
          sent_at?: string
          thread_id: string
        }
        Update: {
          body?: string
          deal_id?: string
          id?: string
          sender_user_id?: string
          sent_at?: string
          thread_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "deal_private_messages_deal_id_fkey"
            columns: ["deal_id"]
            isOneToOne: false
            referencedRelation: "deals"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "deal_private_messages_thread_fk"
            columns: ["thread_id", "deal_id"]
            isOneToOne: false
            referencedRelation: "deal_private_threads"
            referencedColumns: ["id", "deal_id"]
          },
        ]
      }
      deal_private_threads: {
        Row: {
          created_at: string
          deal_id: string
          id: string
        }
        Insert: {
          created_at?: string
          deal_id: string
          id?: string
        }
        Update: {
          created_at?: string
          deal_id?: string
          id?: string
        }
        Relationships: [
          {
            foreignKeyName: "deal_private_threads_deal_id_fkey"
            columns: ["deal_id"]
            isOneToOne: true
            referencedRelation: "deals"
            referencedColumns: ["id"]
          },
        ]
      }
      deals: {
        Row: {
          accepted_at: string
          accepted_by_user_id: string
          application_id: string | null
          brand_workspace_id: string
          campaign_id: string
          campaign_version: number
          created_at: string
          creator_profile_id: string
          creator_user_id: string
          current_contract_version: number
          id: string
          outreach_offer_id: string | null
          stage: Database["public"]["Enums"]["cosign_deal_stage"]
          updated_at: string
        }
        Insert: {
          accepted_at?: string
          accepted_by_user_id: string
          application_id?: string | null
          brand_workspace_id: string
          campaign_id: string
          campaign_version: number
          created_at?: string
          creator_profile_id: string
          creator_user_id: string
          current_contract_version?: number
          id?: string
          outreach_offer_id?: string | null
          stage?: Database["public"]["Enums"]["cosign_deal_stage"]
          updated_at?: string
        }
        Update: {
          accepted_at?: string
          accepted_by_user_id?: string
          application_id?: string | null
          brand_workspace_id?: string
          campaign_id?: string
          campaign_version?: number
          created_at?: string
          creator_profile_id?: string
          creator_user_id?: string
          current_contract_version?: number
          id?: string
          outreach_offer_id?: string | null
          stage?: Database["public"]["Enums"]["cosign_deal_stage"]
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "deals_application_id_fkey"
            columns: ["application_id"]
            isOneToOne: true
            referencedRelation: "campaign_applications"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "deals_brand_workspace_id_fkey"
            columns: ["brand_workspace_id"]
            isOneToOne: false
            referencedRelation: "brand_workspaces"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "deals_campaign_version_fk"
            columns: ["campaign_id", "campaign_version"]
            isOneToOne: false
            referencedRelation: "campaign_versions"
            referencedColumns: ["campaign_id", "version"]
          },
          {
            foreignKeyName: "deals_creator_profile_id_fkey"
            columns: ["creator_profile_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "deals_creator_user_id_fkey"
            columns: ["creator_user_id"]
            isOneToOne: false
            referencedRelation: "creator_accounts"
            referencedColumns: ["user_id"]
          },
          {
            foreignKeyName: "deals_current_contract_version_fk"
            columns: ["id", "current_contract_version"]
            isOneToOne: false
            referencedRelation: "contract_versions"
            referencedColumns: ["deal_id", "version"]
          },
          {
            foreignKeyName: "deals_outreach_offer_id_fkey"
            columns: ["outreach_offer_id"]
            isOneToOne: true
            referencedRelation: "campaign_outreach_offers"
            referencedColumns: ["id"]
          },
        ]
      }
      in_app_notifications: {
        Row: {
          brand_workspace_id: string
          campaign_id: string
          created_at: string
          deal_id: string | null
          email_state: string
          event_type: string
          id: string
          in_app_delivered_at: string
          push_state: string
          read_at: string | null
          recipient_role: string
          recipient_user_id: string
          source_kind: string
          source_message_id: string
          target_path: string
        }
        Insert: {
          brand_workspace_id: string
          campaign_id: string
          created_at: string
          deal_id?: string | null
          email_state?: string
          event_type: string
          id?: string
          in_app_delivered_at?: string
          push_state?: string
          read_at?: string | null
          recipient_role: string
          recipient_user_id: string
          source_kind: string
          source_message_id: string
          target_path: string
        }
        Update: {
          brand_workspace_id?: string
          campaign_id?: string
          created_at?: string
          deal_id?: string | null
          email_state?: string
          event_type?: string
          id?: string
          in_app_delivered_at?: string
          push_state?: string
          read_at?: string | null
          recipient_role?: string
          recipient_user_id?: string
          source_kind?: string
          source_message_id?: string
          target_path?: string
        }
        Relationships: [
          {
            foreignKeyName: "in_app_notifications_brand_workspace_id_fkey"
            columns: ["brand_workspace_id"]
            isOneToOne: false
            referencedRelation: "brand_workspaces"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "in_app_notifications_campaign_id_fkey"
            columns: ["campaign_id"]
            isOneToOne: false
            referencedRelation: "campaigns"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "in_app_notifications_deal_id_fkey"
            columns: ["deal_id"]
            isOneToOne: false
            referencedRelation: "deals"
            referencedColumns: ["id"]
          },
        ]
      }
      profile_media_records: {
        Row: {
          bucket_id: string
          owner_user_id: string
          profile_id: string
          profile_kind: Database["public"]["Enums"]["cosign_profile_kind"]
          registration_request_id: string | null
          storage_path: string
          verified_at: string
        }
        Insert: {
          bucket_id: string
          owner_user_id: string
          profile_id: string
          profile_kind: Database["public"]["Enums"]["cosign_profile_kind"]
          registration_request_id?: string | null
          storage_path: string
          verified_at: string
        }
        Update: {
          bucket_id?: string
          owner_user_id?: string
          profile_id?: string
          profile_kind?: Database["public"]["Enums"]["cosign_profile_kind"]
          registration_request_id?: string | null
          storage_path?: string
          verified_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "profile_media_records_owner_fk"
            columns: ["profile_id", "profile_kind", "owner_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id", "kind", "owner_user_id"]
          },
        ]
      }
      profiles: {
        Row: {
          avatar_path: string | null
          bio: string | null
          completion_request_id: string | null
          created_at: string
          display_name: string
          handle: string
          id: string
          kind: Database["public"]["Enums"]["cosign_profile_kind"]
          owner_user_id: string
          published_at: string | null
          updated_at: string
        }
        Insert: {
          avatar_path?: string | null
          bio?: string | null
          completion_request_id?: string | null
          created_at?: string
          display_name: string
          handle: string
          id?: string
          kind: Database["public"]["Enums"]["cosign_profile_kind"]
          owner_user_id: string
          published_at?: string | null
          updated_at?: string
        }
        Update: {
          avatar_path?: string | null
          bio?: string | null
          completion_request_id?: string | null
          created_at?: string
          display_name?: string
          handle?: string
          id?: string
          kind?: Database["public"]["Enums"]["cosign_profile_kind"]
          owner_user_id?: string
          published_at?: string | null
          updated_at?: string
        }
        Relationships: []
      }
      user_preferences: {
        Row: {
          appearance: string | null
          updated_at: string
          user_id: string
        }
        Insert: {
          appearance?: string | null
          updated_at?: string
          user_id: string
        }
        Update: {
          appearance?: string | null
          updated_at?: string
          user_id?: string
        }
        Relationships: []
      }
    }
    Views: {
      [_ in never]: never
    }
    Functions: {
      get_my_daily_featured_preference: {
        Args: never
        Returns: boolean
      }
      list_daily_featured_creators: {
        Args: never
        Returns: {
          creator_avatar_path: string | null
          creator_bio: string | null
          creator_campaign_types: string[] | null
          creator_display_name: string | null
          creator_experience: string | null
          creator_handle: string | null
          creator_niches: string[] | null
          creator_signature: string[] | null
        }[]
      }
      get_my_product_analytics_preference: {
        Args: never
        Returns: { enabled: boolean; updated_at: string | null; version: number }[]
      }
      save_my_product_analytics_preference: {
        Args: { p_enabled: boolean; p_expected_version: number; p_request_id: string }
        Returns: { enabled: boolean; updated_at: string; version: number }[]
      }
      save_my_product_analytics_preference_web: {
        Args: { p_enabled: boolean; p_expected_version: number; p_request_id: string }
        Returns: { enabled: boolean; updated_at: string; version: number }[]
      }
      set_my_daily_featured_preference: {
        Args: { p_opted_in: boolean }
        Returns: boolean
      }
      record_my_product_analytics_event: {
        Args: {
          p_event_id: string
          p_event_name: string
          p_role: string
          p_route_key: string
          p_session_id: string
        }
        Returns: boolean
      }
      get_product_analytics_summary: {
        Args: never
        Returns: {
          contributing_accounts: number
          event_count: number
          event_name: string
          role: string
          route_key: string
        }[]
      }
      check_in_creator_streak: {
        Args: { p_time_zone: string }
        Returns: {
          checkins_this_week: number
          daily_credits_awarded: number
          local_date: string
          longest_streak_days: number
          streak_days: number
          time_zone: string
          weekly_bonus_credits_awarded: number
        }[]
      }
      has_current_staff_account: {
        Args: never
        Returns: boolean
      }
      accept_campaign_application: {
        Args: {
          p_application_id: string
          p_expected_state: Database["public"]["Enums"]["cosign_application_state"]
          p_request_id: string
        }
        Returns: string
      }
      approve_deal_deliverable: {
        Args: {
          p_deal_id: string
          p_deliverable_id: string
          p_expected_version: number
          p_request_id: string
        }
        Returns: {
          current_version: number
          deliverable_id: string
          state: Database["public"]["Enums"]["cosign_deliverable_state"]
        }[]
      }
      begin_brand_signup: {
        Args: { p_display_name: string; p_handle: string }
        Returns: string
      }
      begin_creator_signup: {
        Args: { p_display_name: string; p_handle: string }
        Returns: string
      }
      begin_deal_deliverable_review: {
        Args: {
          p_deal_id: string
          p_deliverable_id: string
          p_expected_version: number
          p_request_id: string
        }
        Returns: {
          current_version: number
          deliverable_id: string
          state: Database["public"]["Enums"]["cosign_deliverable_state"]
        }[]
      }
      brand_work_email_is_verified: {
        Args: { p_profile_id: string }
        Returns: boolean
      }
      close_campaign_listing: {
        Args: {
          p_campaign_id: string
          p_expected_published_version: number
          p_expected_state: Database["public"]["Enums"]["cosign_campaign_state"]
          p_request_id: string
        }
        Returns: Database["public"]["Enums"]["cosign_campaign_state"]
      }
      complete_brand_onboarding: {
        Args: {
          p_expected_revision: number
          p_profile_id: string
          p_request_id: string
        }
        Returns: string
      }
      complete_creator_onboarding: {
        Args: {
          p_expected_revision: number
          p_profile_id: string
          p_request_id: string
        }
        Returns: string
      }
      count_my_unread_in_app_notifications: { Args: never; Returns: number }
      count_my_unread_in_app_notifications_for_role: {
        Args: { p_role: string }
        Returns: number
      }
      create_campaign_draft: {
        Args: {
          p_kind: Database["public"]["Enums"]["cosign_campaign_type"]
          p_request_id: string
          p_visibility: Database["public"]["Enums"]["cosign_campaign_visibility"]
          p_workspace_id: string
        }
        Returns: string
      }
      get_application_receipt: {
        Args: { p_campaign_id: string; p_campaign_version: number }
        Returns: string
      }
      get_creator_application_status: {
        Args: { p_campaign_id: string; p_campaign_version: number }
        Returns: {
          application_id: string
          application_state: Database["public"]["Enums"]["cosign_application_state"]
        }[]
      }
      get_creator_application_statuses: {
        Args: { p_campaign_ids: string[]; p_campaign_versions: number[] }
        Returns: {
          application_id: string
          application_state: Database["public"]["Enums"]["cosign_application_state"]
          campaign_id: string
          campaign_version: number
        }[]
      }
      get_brand_applicant: {
        Args: { p_application_id: string; p_campaign_id: string }
        Returns: {
          application_id: string
          application_state: Database["public"]["Enums"]["cosign_application_state"]
          campaign_id: string
          campaign_version: number
          creator_avatar_path: string
          creator_bio: string
          creator_display_name: string
          creator_experience: string
          creator_handle: string
          creator_niches: string[]
          creator_profile_id: string
          creator_signature: string[]
          creator_work_example_urls: string[]
          pitch: string
          selected_accounts: Json
          submitted_at: string
        }[]
      }
      get_campaign_room_context: {
        Args: { p_campaign_id: string }
        Returns: {
          account_requirements: string
          archived: boolean
          brief: string
          campaign_id: string
          campaign_type: string
          deliverables_summary: string
          due_at: string
          requirements: string
          rights_summary: string
          title: string
        }[]
      }
      get_creator_deal_workspace: {
        Args: { p_deal_id: string }
        Returns: {
          accepted_at: string
          account_requirements: string
          brand_avatar_path: string
          brand_display_name: string
          brand_handle: string
          brand_profile_id: string
          brief: string
          campaign_id: string
          campaign_type: Database["public"]["Enums"]["cosign_campaign_type"]
          campaign_version: number
          deal_id: string
          deal_origin: string
          deal_stage: Database["public"]["Enums"]["cosign_deal_stage"]
          deliverable_items: Json
          deliverables_summary: string
          due_at: string
          examples: Json
          requirements: string
          rights_summary: string
          shop_images: Json
          title: string
        }[]
      }
      get_my_creator_quests: {
        Args: never
        Returns: {
          completed_count: number
          description: string
          repeatable: boolean
          reward_credits: number
          task_key: string
          title: string
        }[]
      }
      get_my_daily_quest_snapshot: {
        Args: never
        Returns: Json
      }
      get_public_campaign_detail: {
        Args: { p_campaign_id: string }
        Returns: Json
      }
      list_brand_applicants: {
        Args: {
          p_before_at?: string
          p_before_id?: string
          p_campaign_id: string
          p_campaign_version?: number
          p_filter?: string
          p_limit?: number
          p_search?: string
        }
        Returns: {
          application_id: string
          application_state: Database["public"]["Enums"]["cosign_application_state"]
          campaign_id: string
          campaign_version: number
          creator_avatar_path: string
          creator_bio: string
          creator_display_name: string
          creator_experience: string
          creator_handle: string
          creator_niches: string[]
          creator_profile_id: string
          creator_signature: string[]
          creator_work_example_urls: string[]
          pitch: string
          selected_accounts: Json
          submitted_at: string
        }[]
      }
      list_brand_campaign_summaries: {
        Args: {
          p_before_at?: string
          p_before_id?: string
          p_limit?: number
          p_workspace_id: string
        }
        Returns: {
          all_pending_review_count: number
          applicant_count: number
          application_intake: Database["public"]["Enums"]["cosign_application_intake"]
          applications_close_at: string
          campaign_id: string
          campaign_state: Database["public"]["Enums"]["cosign_campaign_state"]
          campaign_type: Database["public"]["Enums"]["cosign_campaign_type"]
          commission_terms: string
          currency_code: string
          deliverables_summary: string
          flat_pay_minor: number
          latest_draft_title: string
          latest_version: number
          pending_review_count: number
          product_terms: string
          published_version: number
          reimbursement_terms: string
          title: string
          updated_at: string
          visibility: Database["public"]["Enums"]["cosign_campaign_visibility"]
          edit_campaigns_visible: boolean
          review_applications_visible: boolean
          budget_visible: boolean
        }[]
      }
      list_brand_discoverable_creators: {
        Args: {
          p_before_at?: string
          p_before_id?: string
          p_campaign_type?: string
          p_limit?: number
          p_search?: string
          p_workspace_id: string
        }
        Returns: {
          creator_avatar_path: string
          creator_bio: string
          creator_campaign_types: string[]
          creator_display_name: string
          creator_experience: string
          creator_handle: string
          creator_niches: string[]
          creator_profile_id: string
          creator_signature: string[]
          published_at: string
        }[]
      }
      list_brand_private_inbox: {
        Args: {
          p_before_at?: string
          p_before_id?: string
          p_limit?: number
          p_workspace_id: string
        }
        Returns: {
          accepted_at: string
          activity_at: string
          campaign_id: string
          campaign_title: string
          campaign_type: Database["public"]["Enums"]["cosign_campaign_type"]
          campaign_version: number
          creator_display_name: string
          creator_handle: string
          creator_profile_id: string
          deal_id: string
          deal_origin: string
          deal_stage: Database["public"]["Enums"]["cosign_deal_stage"]
          last_message_at: string
          last_message_preview: string
          last_message_sender_role: string
        }[]
      }
      list_campaign_room_messages: {
        Args: {
          p_before_at?: string
          p_before_id?: string
          p_campaign_id: string
          p_channel: string
          p_limit?: number
        }
        Returns: {
          body: string
          message_id: string
          sender_role: string
          sent_at: string
          sent_by_me: boolean
        }[]
      }
      list_creator_deal_cards: {
        Args: { p_before_at?: string; p_before_id?: string; p_limit?: number }
        Returns: {
          accepted_at: string
          brand_avatar_path: string
          brand_display_name: string
          brand_handle: string
          brand_profile_id: string
          campaign_id: string
          campaign_type: Database["public"]["Enums"]["cosign_campaign_type"]
          campaign_version: number
          deal_id: string
          deal_origin: string
          deal_stage: Database["public"]["Enums"]["cosign_deal_stage"]
          outreach_offer_state: Database["public"]["Enums"]["cosign_outreach_offer_state"] | null
          creator_response: string | null
          outreach_expires_at: string | null
          title: string
        }[]
      }
      list_deal_deliverables: {
        Args: { p_deal_id: string }
        Returns: {
          campaign_item_id: string
          current_request_id: string
          current_submitted_at: string
          current_submitted_by_me: boolean
          current_url: string
          current_version: number
          deliverable_id: string
          instructions: string
          item_position: number
          review_history: Json
          review_started_at: string
          reviewed_version: number
          state: Database["public"]["Enums"]["cosign_deliverable_state"]
          submission_history: Json
          title: string
          workflow_open: boolean
        }[]
      }
      list_deal_private_messages: {
        Args: {
          p_before_at?: string
          p_before_id?: string
          p_deal_id: string
          p_limit?: number
        }
        Returns: {
          body: string
          message_id: string
          sender_role: string
          sent_at: string
          sent_by_me: boolean
        }[]
      }
      list_my_in_app_notifications: {
        Args: { p_before_at?: string; p_before_id?: string; p_limit?: number }
        Returns: {
          campaign_id: string
          created_at: string
          deal_id: string
          event_type: string
          notification_id: string
          read_at: string
          source_message_id: string
          target_path: string
        }[]
      }
      list_my_in_app_notifications_for_role: {
        Args: {
          p_before_at?: string
          p_before_id?: string
          p_limit?: number
          p_role: string
        }
        Returns: {
          campaign_id: string
          created_at: string
          deal_id: string
          event_type: string
          notification_id: string
          read_at: string
          source_message_id: string
          target_path: string
        }[]
      }
      list_public_campaign_cards: {
        Args: {
          p_before_at?: string
          p_before_id?: string
          p_kind?: Database["public"]["Enums"]["cosign_campaign_type"]
          p_limit?: number
          p_search?: string
        }
        Returns: {
          application_intake: Database["public"]["Enums"]["cosign_application_intake"]
          applications_close_at: string
          brand_avatar_path: string
          brand_display_name: string
          brand_handle: string
          brand_profile_id: string
          campaign_id: string
          campaign_type: Database["public"]["Enums"]["cosign_campaign_type"]
          commission_terms: string
          currency_code: string
          deliverables_summary: string
          flat_pay_minor: number
          product_terms: string
          published_at: string
          published_version: number
          reimbursement_terms: string
          shop_image_path: string
          title: string
        }[]
      }
      mark_my_in_app_notification_read: {
        Args: { p_notification_id: string }
        Returns: string
      }
      mark_campaign_application_under_review: {
        Args: {
          p_application_id: string
          p_brand_workspace_id: string
          p_campaign_version: number
          p_expected_state: Database["public"]["Enums"]["cosign_application_state"]
          p_request_id: string
        }
        Returns: Database["public"]["Enums"]["cosign_application_state"]
      }
      pass_campaign_application: {
        Args: {
          p_application_id: string
          p_expected_state: Database["public"]["Enums"]["cosign_application_state"]
          p_request_id: string
        }
        Returns: Database["public"]["Enums"]["cosign_application_state"]
      }
      publish_public_campaign: {
        Args: {
          p_campaign_id: string
          p_expected_version: number
          p_request_id: string
        }
        Returns: number
      }
      record_brand_work_email_verification: {
        Args: {
          p_email: string
          p_profile_id: string
          p_verification_id: string
        }
        Returns: string
      }
      register_profile_media: {
        Args: {
          p_bucket_id: string
          p_object_name: string
          p_profile_id: string
          p_request_id: string
        }
        Returns: string
      }
      register_shop_campaign_media: {
        Args: {
          p_campaign_id: string
          p_object_name: string
          p_request_id: string
        }
        Returns: string
      }
      request_deal_deliverable_revision: {
        Args: {
          p_deal_id: string
          p_deliverable_id: string
          p_expected_version: number
          p_feedback: string
          p_request_id: string
        }
        Returns: {
          current_version: number
          deliverable_id: string
          state: Database["public"]["Enums"]["cosign_deliverable_state"]
        }[]
      }
      save_meta_ads_campaign_draft: {
        Args: {
          p_account_requirements?: string
          p_ad_budget_currency_code?: string
          p_brief?: string
          p_campaign_id: string
          p_commission_terms?: string
          p_creative_scope?: string
          p_currency_code?: string
          p_deliverables_summary?: string
          p_due_at?: string
          p_example_notes?: string[]
          p_example_urls?: string[]
          p_expected_version: number
          p_flat_pay_minor?: number
          p_planned_ad_budget_minor?: number
          p_product_terms?: string
          p_reimbursement_terms?: string
          p_request_id: string
          p_requirements?: string
          p_rights_summary?: string
          p_title?: string
          p_usage_terms?: string
        }
        Returns: number
      }
      save_meta_ads_campaign_draft_with_deliverables: {
        Args: {
          p_account_requirements?: string
          p_ad_budget_currency_code?: string
          p_brief?: string
          p_campaign_id: string
          p_commission_terms?: string
          p_creative_scope?: string
          p_currency_code?: string
          p_deliverable_items?: Json
          p_deliverables_summary?: string
          p_due_at?: string
          p_example_notes?: string[]
          p_example_urls?: string[]
          p_expected_version: number
          p_flat_pay_minor?: number
          p_planned_ad_budget_minor?: number
          p_product_terms?: string
          p_reimbursement_terms?: string
          p_request_id: string
          p_requirements?: string
          p_rights_summary?: string
          p_title?: string
          p_usage_terms?: string
        }
        Returns: number
      }
      save_shop_campaign_draft: {
        Args: {
          p_account_requirements?: string
          p_brief?: string
          p_campaign_id: string
          p_commission_terms?: string
          p_currency_code?: string
          p_deliverables_summary?: string
          p_due_at?: string
          p_example_notes?: string[]
          p_example_urls?: string[]
          p_expected_version: number
          p_flat_pay_minor?: number
          p_product_image_paths?: string[]
          p_product_name?: string
          p_product_terms?: string
          p_product_video_url?: string
          p_reimbursement_terms?: string
          p_request_id: string
          p_requirements?: string
          p_rights_summary?: string
          p_shop_product_url?: string
          p_title?: string
        }
        Returns: number
      }
      save_shop_campaign_draft_with_deliverables: {
        Args: {
          p_account_requirements?: string
          p_brief?: string
          p_campaign_id: string
          p_commission_terms?: string
          p_currency_code?: string
          p_deliverable_items?: Json
          p_deliverables_summary?: string
          p_due_at?: string
          p_example_notes?: string[]
          p_example_urls?: string[]
          p_expected_version: number
          p_flat_pay_minor?: number
          p_product_image_paths?: string[]
          p_product_name?: string
          p_product_terms?: string
          p_product_video_url?: string
          p_reimbursement_terms?: string
          p_request_id: string
          p_requirements?: string
          p_rights_summary?: string
          p_shop_product_url?: string
          p_title?: string
        }
        Returns: number
      }
      save_ugc_campaign_draft: {
        Args: {
          p_account_requirements?: string
          p_brief?: string
          p_campaign_id: string
          p_commission_terms?: string
          p_currency_code?: string
          p_deliverables_summary?: string
          p_due_at?: string
          p_example_notes?: string[]
          p_example_urls?: string[]
          p_expected_version: number
          p_flat_pay_minor?: number
          p_posting_model?: string
          p_product_terms?: string
          p_reimbursement_terms?: string
          p_request_id: string
          p_required_platform?: string
          p_requirements?: string
          p_revision_rounds?: number
          p_rights_summary?: string
          p_title?: string
          p_usage_terms?: string
        }
        Returns: number
      }
      save_ugc_campaign_draft_with_deliverables: {
        Args: {
          p_account_requirements?: string
          p_brief?: string
          p_campaign_id: string
          p_commission_terms?: string
          p_currency_code?: string
          p_deliverable_items?: Json
          p_deliverables_summary?: string
          p_due_at?: string
          p_example_notes?: string[]
          p_example_urls?: string[]
          p_expected_version: number
          p_flat_pay_minor?: number
          p_posting_model?: string
          p_product_terms?: string
          p_reimbursement_terms?: string
          p_request_id: string
          p_required_platform?: string
          p_requirements?: string
          p_revision_rounds?: number
          p_rights_summary?: string
          p_title?: string
          p_usage_terms?: string
        }
        Returns: number
      }
      get_brand_workspace_ownership_options: {
        Args: { p_workspace_id: string }
        Returns: { workspace_id: string; primary_owner_user_id: string; eligible_target_ids: string[] }[]
      }
      get_my_brand_workspace_transfer_receipt: {
        Args: {
          p_workspace_id: string
          p_new_owner_user_id: string
          p_expected_member_version: number
          p_request_id: string
        }
        Returns: BrandOwnershipTransferRow[]
      }
      transfer_brand_workspace_ownership: {
        Args: Database["public"]["Functions"]["get_my_brand_workspace_transfer_receipt"]["Args"]
        Returns: BrandOwnershipTransferRow[]
      }
      get_my_content_report_receipt: {
        Args: { p_request_id: string }
        Returns: string | null
      }
      submit_content_safety_report: {
        Args: {
          p_kind: string
          p_content_id: string
          p_context_id: string | null
          p_version: number | null
          p_category: string
          p_details: string
          p_request_id: string
        }
        Returns: string
      }
      submit_content_safety_report_web: {
        Args: {
          p_kind: string
          p_content_id: string
          p_context_id: string | null
          p_version: number | null
          p_category: string
          p_details: string
          p_request_id: string
        }
        Returns: string
      }
      list_safety_report_content: {
        Args: { p_report_ids: string[] }
        Returns: {
          report_id: string
          content_kind: string
          content_id: string
          context_id: string | null
          content_version: number | null
        }[]
      }
      get_my_deal_review_state: {
        Args: { p_deal_id: string }
        Returns: {
          review_available: boolean
          review_submitted: boolean
          review_published: boolean
          my_rating: number | null
          counterpart_rating: number | null
          review_window_closes_at: string | null
        }[]
      }
      submit_my_deal_review: {
        Args: { p_deal_id: string; p_rating: number; p_request_id: string }
        Returns: undefined
      }
      get_published_creator_review_summary: {
        Args: { p_creator_profile_id: string }
        Returns: { rating_count: number; average_rating: number | null }[]
      }
      get_brand_pre_start_withdrawal: {
        Args: { p_deal_id: string; p_workspace_id: string }
        Returns: {
          deal_id: string
          contract_version: number
          contract_state: Database["public"]["Enums"]["cosign_contract_state"]
          state_token: string | null
          withdrawn: boolean
        }[]
      }
      withdraw_brand_pre_start_agreement: {
        Args: {
          p_deal_id: string
          p_workspace_id: string
          p_expected_contract_version: number
          p_expected_state: string
          p_request_id: string
        }
        Returns: Database["public"]["Enums"]["cosign_contract_state"]
      }
      respond_to_campaign_outreach_offer: {
        Args: {
          p_action: string
          p_deal_id: string
          p_expected_state: Database["public"]["Enums"]["cosign_outreach_offer_state"]
          p_request_id: string
        }
        Returns: {
          creator_response: string
          deal_id: string
        }[]
      }
      send_campaign_outreach_offer: {
        Args: {
          p_campaign_id: string
          p_creator_profile_id: string
          p_expected_version: number
          p_expected_actor_id: string
          p_message: string
          p_message_id: string
          p_request_id: string
          p_workspace_id: string
        }
        Returns: string
      }
      send_campaign_room_message: {
        Args: {
          p_body: string
          p_campaign_id: string
          p_channel: string
          p_message_id: string
        }
        Returns: string
      }
      send_deal_private_message: {
        Args: { p_body: string; p_deal_id: string; p_message_id: string }
        Returns: string
      }
      set_campaign_application_intake: {
        Args: {
          p_campaign_id: string
          p_expected_intake: Database["public"]["Enums"]["cosign_application_intake"]
          p_expected_published_version: number
          p_next_intake: Database["public"]["Enums"]["cosign_application_intake"]
          p_request_id: string
        }
        Returns: Database["public"]["Enums"]["cosign_application_intake"]
      }
      submit_campaign_application: {
        Args: {
          p_campaign_id: string
          p_expected_published_version: number
          p_pitch: string
          p_request_id: string
          p_selected_connection_ids: string[]
        }
        Returns: string
      }
      submit_deal_deliverable_link: {
        Args: {
          p_deal_id: string
          p_deliverable_id: string
          p_expected_version: number
          p_request_id: string
          p_url: string
        }
        Returns: {
          current_version: number
          deliverable_id: string
          state: Database["public"]["Enums"]["cosign_deliverable_state"]
        }[]
      }
    }
    Enums: {
      cosign_application_intake: "open" | "paused" | "closed"
      cosign_application_state:
        | "submitted"
        | "under_review"
        | "accepted"
        | "passed"
        | "withdrawn_by_creator"
        | "campaign_closed"
      cosign_campaign_state:
        | "draft"
        | "pending_checks"
        | "published"
        | "paused"
        | "filled_or_closed"
        | "archived"
        | "removed"
      cosign_campaign_type: "tiktok_shop" | "ugc" | "meta_ads"
      cosign_campaign_visibility: "public" | "invite_only"
      cosign_contract_state:
        | "draft_generated"
        | "brand_review"
        | "sent"
        | "creator_review"
        | "negotiating"
        | "superseded"
        | "signed"
        | "withdrawn_pre_start"
        | "voided"
        | "completed_archive"
      cosign_deal_stage:
        | "accepted_or_outreach"
        | "contract_pending"
        | "signed_pre_start"
        | "in_progress"
        | "creator_marked_complete"
        | "brand_dispute"
        | "approved"
        | "payment_due"
        | "payment_in_progress"
        | "completed"
        | "read_only_archive"
      cosign_deliverable_state:
        | "not_started"
        | "submitted"
        | "replaced_pre_review"
        | "in_review"
        | "revision_requested"
        | "resubmitted"
        | "approved"
      cosign_outreach_offer_state:
        | "created"
        | "sent"
        | "opened"
        | "negotiating"
        | "contract_ready"
        | "withdrawn_pre_start"
        | "accepted_signed"
      cosign_profile_kind: "creator" | "brand"
      cosign_social_connection_state:
        | "authorization_pending"
        | "connected"
        | "sync_pending"
        | "healthy"
        | "permission_limited"
        | "disconnected"
        | "revoked"
        | "provider_unavailable"
      cosign_social_platform:
        | "tiktok"
        | "tiktok_shop"
        | "instagram"
        | "facebook"
        | "youtube"
    }
    CompositeTypes: {
      [_ in never]: never
    }
  }
}

type DatabaseWithoutInternals = Omit<Database, "__InternalSupabase">

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "public">]

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] &
        DefaultSchema["Views"])
    ? (DefaultSchema["Tables"] &
        DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
        Row: infer R
      }
      ? R
      : never
    : never

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Insert: infer I
      }
      ? I
      : never
    : never

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Update: infer U
      }
      ? U
      : never
    : never

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends (DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never) = never,
> = DefaultSchemaEnumNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
    ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
    : never

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends (PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never) = never,
> = PublicCompositeTypeNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
    ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
    : never

export const Constants = {
  public: {
    Enums: {
      cosign_application_intake: ["open", "paused", "closed"],
      cosign_application_state: [
        "submitted",
        "under_review",
        "accepted",
        "passed",
        "withdrawn_by_creator",
        "campaign_closed",
      ],
      cosign_campaign_state: [
        "draft",
        "pending_checks",
        "published",
        "paused",
        "filled_or_closed",
        "archived",
        "removed",
      ],
      cosign_campaign_type: ["tiktok_shop", "ugc", "meta_ads"],
      cosign_campaign_visibility: ["public", "invite_only"],
      cosign_contract_state: [
        "draft_generated",
        "brand_review",
        "sent",
        "creator_review",
        "negotiating",
        "superseded",
        "signed",
        "withdrawn_pre_start",
        "voided",
        "completed_archive",
      ],
      cosign_deal_stage: [
        "accepted_or_outreach",
        "contract_pending",
        "signed_pre_start",
        "in_progress",
        "creator_marked_complete",
        "brand_dispute",
        "approved",
        "payment_due",
        "payment_in_progress",
        "completed",
        "read_only_archive",
      ],
      cosign_deliverable_state: [
        "not_started",
        "submitted",
        "replaced_pre_review",
        "in_review",
        "revision_requested",
        "resubmitted",
        "approved",
      ],
      cosign_outreach_offer_state: [
        "created",
        "sent",
        "opened",
        "negotiating",
        "contract_ready",
        "withdrawn_pre_start",
        "accepted_signed",
      ],
      cosign_profile_kind: ["creator", "brand"],
      cosign_social_connection_state: [
        "authorization_pending",
        "connected",
        "sync_pending",
        "healthy",
        "permission_limited",
        "disconnected",
        "revoked",
        "provider_unavailable",
      ],
      cosign_social_platform: [
        "tiktok",
        "tiktok_shop",
        "instagram",
        "facebook",
        "youtube",
      ],
    },
  },
} as const
