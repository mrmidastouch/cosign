// Generated from the connected Cosign Supabase project's public schema on 2026-09-25.
// Regenerate after a migration; do not edit table or RPC signatures by hand.
export type Json =
  | string
  | number
  | boolean
  | null
  | { [key: string]: Json | undefined }
  | Json[]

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
          about: string
          campaign_types: string[]
          created_at: string
          industry: string
          partnership_goal: string
          profile_id: string
          website: string | null
          years_in_business: number
        }
        Insert: {
          about: string
          campaign_types: string[]
          created_at?: string
          industry: string
          partnership_goal: string
          profile_id: string
          website?: string | null
          years_in_business: number
        }
        Update: {
          about?: string
          campaign_types?: string[]
          created_at?: string
          industry?: string
          partnership_goal?: string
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
      creator_accounts: {
        Row: {
          created_at: string
          onboarding_state: string
          profile_id: string
          profile_kind: Database["public"]["Enums"]["cosign_profile_kind"]
          updated_at: string
          user_id: string
        }
        Insert: {
          created_at?: string
          onboarding_state?: string
          profile_id: string
          profile_kind?: Database["public"]["Enums"]["cosign_profile_kind"]
          updated_at?: string
          user_id: string
        }
        Update: {
          created_at?: string
          onboarding_state?: string
          profile_id?: string
          profile_kind?: Database["public"]["Enums"]["cosign_profile_kind"]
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
      begin_brand_signup: {
        Args: { p_display_name: string; p_handle: string }
        Returns: string
      }
      begin_creator_signup: {
        Args: { p_display_name: string; p_handle: string }
        Returns: string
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
      register_profile_media: {
        Args: {
          p_bucket_id: string
          p_object_name: string
          p_profile_id: string
          p_request_id: string
        }
        Returns: string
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
