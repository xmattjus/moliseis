export type Json = string | number | boolean | null | {
  [key: string]: Json | undefined;
} | Json[];

export type Database = {
  graphql_public: {
    Tables: {
      [_ in never]: never;
    };
    Views: {
      [_ in never]: never;
    };
    Functions: {
      graphql: {
        Args: {
          extensions?: Json;
          operationName?: string;
          query?: string;
          variables?: Json;
        };
        Returns: Json;
      };
    };
    Enums: {
      [_ in never]: never;
    };
    CompositeTypes: {
      [_ in never]: never;
    };
  };
  public: {
    Tables: {
      cities: {
        Row: {
          created_at: string;
          deleted_at: string | null;
          description_delta: Json | null;
          id: number;
          modified_at: string;
          name: string;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string;
          deleted_at?: string | null;
          description_delta?: Json | null;
          id?: never;
          modified_at?: string;
          name: string;
        };
        Update: {
          created_at?: string;
          deleted_at?: string | null;
          description_delta?: Json | null;
          id?: never;
          modified_at?: string;
          name?: string;
        };
        Relationships: [];
      };
      content_submissions: {
        Row: {
          address: string | null;
          all_day: boolean;
          category: Database["public"]["Enums"]["content_category"];
          city: string;
          client_submission_id: string | null;
          created_at: string;
          description: string | null;
          description_delta: Json | null;
          end_date: string | null;
          external_event_record_id: number | null;
          external_moderation_hash: string | null;
          external_normalization_version: number | null;
          external_normalized: Json | null;
          handled_at: string | null;
          handled_by: string | null;
          id: number;
          internal_notes: string | null;
          latitude: number | null;
          longitude: number | null;
          modified_at: string;
          name: string;
          promoted_event_id: number | null;
          promoted_place_id: number | null;
          rejection_reason: string | null;
          source_asset_import_claimed_at: string | null;
          start_date: string | null;
          status: Database["public"]["Enums"]["submission_status"];
          target_event_id: number | null;
          user_id: string;
        };
        ComputedFields: never;
        Insert: {
          address?: string | null;
          all_day?: boolean;
          category?: Database["public"]["Enums"]["content_category"];
          city: string;
          client_submission_id?: string | null;
          created_at?: string;
          description?: string | null;
          description_delta?: Json | null;
          end_date?: string | null;
          external_event_record_id?: number | null;
          external_moderation_hash?: string | null;
          external_normalization_version?: number | null;
          external_normalized?: Json | null;
          handled_at?: string | null;
          handled_by?: string | null;
          id?: never;
          internal_notes?: string | null;
          latitude?: number | null;
          longitude?: number | null;
          modified_at?: string;
          name: string;
          promoted_event_id?: number | null;
          promoted_place_id?: number | null;
          rejection_reason?: string | null;
          source_asset_import_claimed_at?: string | null;
          start_date?: string | null;
          status?: Database["public"]["Enums"]["submission_status"];
          target_event_id?: number | null;
          user_id: string;
        };
        Update: {
          address?: string | null;
          all_day?: boolean;
          category?: Database["public"]["Enums"]["content_category"];
          city?: string;
          client_submission_id?: string | null;
          created_at?: string;
          description?: string | null;
          description_delta?: Json | null;
          end_date?: string | null;
          external_event_record_id?: number | null;
          external_moderation_hash?: string | null;
          external_normalization_version?: number | null;
          external_normalized?: Json | null;
          handled_at?: string | null;
          handled_by?: string | null;
          id?: never;
          internal_notes?: string | null;
          latitude?: number | null;
          longitude?: number | null;
          modified_at?: string;
          name?: string;
          promoted_event_id?: number | null;
          promoted_place_id?: number | null;
          rejection_reason?: string | null;
          source_asset_import_claimed_at?: string | null;
          start_date?: string | null;
          status?: Database["public"]["Enums"]["submission_status"];
          target_event_id?: number | null;
          user_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: "content_submissions_external_event_record_id_fkey";
            columns: ["external_event_record_id"];
            isOneToOne: false;
            referencedRelation: "external_event_records";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "content_submissions_promoted_event_id_fkey";
            columns: ["promoted_event_id"];
            isOneToOne: true;
            referencedRelation: "events";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "content_submissions_promoted_place_id_fkey";
            columns: ["promoted_place_id"];
            isOneToOne: true;
            referencedRelation: "places";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "content_submissions_target_event_id_fkey";
            columns: ["target_event_id"];
            isOneToOne: false;
            referencedRelation: "events";
            referencedColumns: ["id"];
          },
        ];
      };
      events: {
        Row: {
          all_day: boolean;
          category: Database["public"]["Enums"]["content_category"];
          city_id: number | null;
          created_at: string;
          deleted_at: string | null;
          description: string | null;
          description_delta: Json | null;
          end_date: string | null;
          id: number;
          latitude: number;
          longitude: number;
          modified_at: string;
          name: string;
          start_date: string;
        };
        ComputedFields: never;
        Insert: {
          all_day?: boolean;
          category?: Database["public"]["Enums"]["content_category"];
          city_id?: number | null;
          created_at?: string;
          deleted_at?: string | null;
          description?: string | null;
          description_delta?: Json | null;
          end_date?: string | null;
          id?: never;
          latitude: number;
          longitude: number;
          modified_at?: string;
          name: string;
          start_date: string;
        };
        Update: {
          all_day?: boolean;
          category?: Database["public"]["Enums"]["content_category"];
          city_id?: number | null;
          created_at?: string;
          deleted_at?: string | null;
          description?: string | null;
          description_delta?: Json | null;
          end_date?: string | null;
          id?: never;
          latitude?: number;
          longitude?: number;
          modified_at?: string;
          name?: string;
          start_date?: string;
        };
        Relationships: [
          {
            foreignKeyName: "events_city_id_fkey";
            columns: ["city_id"];
            isOneToOne: false;
            referencedRelation: "cities";
            referencedColumns: ["id"];
          },
        ];
      };
      external_event_image_uploads: {
        Row: {
          claimed_at: string;
          content_submission_id: number | null;
          public_id: string;
          state: string;
        };
        ComputedFields: never;
        Insert: {
          claimed_at?: string;
          content_submission_id?: number | null;
          public_id?: string;
          state?: string;
        };
        Update: {
          claimed_at?: string;
          content_submission_id?: number | null;
          public_id?: string;
          state?: string;
        };
        Relationships: [
          {
            foreignKeyName:
              "external_event_image_uploads_content_submission_id_fkey";
            columns: ["content_submission_id"];
            isOneToOne: false;
            referencedRelation: "content_submissions";
            referencedColumns: ["id"];
          },
        ];
      };
      external_event_records: {
        Row: {
          created_at: string;
          event_id: number | null;
          external_id: string;
          id: number;
          ignored_at: string | null;
          metadata: NonNullable<Json>;
          metadata_version: number;
          moderation_hash: string;
          modified_at: string;
          normalization_version: number;
          normalized: NonNullable<Json>;
          occurrence_key: string | null;
          proposed_hash: string | null;
          proposed_normalization_version: number | null;
          proposed_normalized: Json | null;
          provider: string;
          source_url: string | null;
        };
        ComputedFields: never;
        Insert: {
          created_at?: string;
          event_id?: number | null;
          external_id: string;
          id?: never;
          ignored_at?: string | null;
          metadata?: NonNullable<Json>;
          metadata_version: number;
          moderation_hash: string;
          modified_at?: string;
          normalization_version: number;
          normalized: NonNullable<Json>;
          occurrence_key?: string | null;
          proposed_hash?: string | null;
          proposed_normalization_version?: number | null;
          proposed_normalized?: Json | null;
          provider: string;
          source_url?: string | null;
        };
        Update: {
          created_at?: string;
          event_id?: number | null;
          external_id?: string;
          id?: never;
          ignored_at?: string | null;
          metadata?: NonNullable<Json>;
          metadata_version?: number;
          moderation_hash?: string;
          modified_at?: string;
          normalization_version?: number;
          normalized?: NonNullable<Json>;
          occurrence_key?: string | null;
          proposed_hash?: string | null;
          proposed_normalization_version?: number | null;
          proposed_normalized?: Json | null;
          provider?: string;
          source_url?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: "external_event_records_event_id_fkey";
            columns: ["event_id"];
            isOneToOne: false;
            referencedRelation: "events";
            referencedColumns: ["id"];
          },
        ];
      };
      media: {
        Row: {
          author: string | null;
          created_at: string;
          deleted_at: string | null;
          description: string | null;
          event_id: number | null;
          height: number;
          id: number;
          license: string | null;
          license_url: string | null;
          modified_at: string;
          place_id: number | null;
          url: string;
          width: number;
        };
        ComputedFields: never;
        Insert: {
          author?: string | null;
          created_at?: string;
          deleted_at?: string | null;
          description?: string | null;
          event_id?: number | null;
          height: number;
          id?: never;
          license?: string | null;
          license_url?: string | null;
          modified_at?: string;
          place_id?: number | null;
          url: string;
          width: number;
        };
        Update: {
          author?: string | null;
          created_at?: string;
          deleted_at?: string | null;
          description?: string | null;
          event_id?: number | null;
          height?: number;
          id?: never;
          license?: string | null;
          license_url?: string | null;
          modified_at?: string;
          place_id?: number | null;
          url?: string;
          width?: number;
        };
        Relationships: [
          {
            foreignKeyName: "media_event_id_fkey";
            columns: ["event_id"];
            isOneToOne: false;
            referencedRelation: "events";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "media_place_id_fkey";
            columns: ["place_id"];
            isOneToOne: false;
            referencedRelation: "places";
            referencedColumns: ["id"];
          },
        ];
      };
      places: {
        Row: {
          category: Database["public"]["Enums"]["content_category"];
          city_id: number | null;
          created_at: string;
          deleted_at: string | null;
          description: string | null;
          description_delta: Json | null;
          id: number;
          latitude: number;
          longitude: number;
          modified_at: string;
          name: string;
        };
        ComputedFields: never;
        Insert: {
          category?: Database["public"]["Enums"]["content_category"];
          city_id?: number | null;
          created_at?: string;
          deleted_at?: string | null;
          description?: string | null;
          description_delta?: Json | null;
          id?: never;
          latitude: number;
          longitude: number;
          modified_at?: string;
          name: string;
        };
        Update: {
          category?: Database["public"]["Enums"]["content_category"];
          city_id?: number | null;
          created_at?: string;
          deleted_at?: string | null;
          description?: string | null;
          description_delta?: Json | null;
          id?: never;
          latitude?: number;
          longitude?: number;
          modified_at?: string;
          name?: string;
        };
        Relationships: [
          {
            foreignKeyName: "places_city_id_fkey";
            columns: ["city_id"];
            isOneToOne: false;
            referencedRelation: "cities";
            referencedColumns: ["id"];
          },
        ];
      };
      submission_copy_reservations: {
        Row: {
          id: number;
          images: number;
          reserved_at: string;
          user_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          id?: never;
          images: number;
          reserved_at?: string;
          user_id?: string | null;
        };
        Update: {
          id?: never;
          images?: number;
          reserved_at?: string;
          user_id?: string | null;
        };
        Relationships: [];
      };
      submission_image_cleanup_runs: {
        Row: {
          blocked: boolean;
          complete: boolean;
          copies_destroyed: number;
          copies_kept: number;
          copies_listed: number;
          copies_undestroyed: number;
          dry_run: boolean;
          ended_at: string | null;
          id: number;
          listing_capacity: number;
          mode: string;
          started_at: string;
          uploads_destroyed: number;
          uploads_kept: number;
          uploads_listed: number;
          uploads_undestroyed: number;
        };
        ComputedFields: never;
        Insert: {
          blocked?: boolean;
          complete?: boolean;
          copies_destroyed?: number;
          copies_kept?: number;
          copies_listed?: number;
          copies_undestroyed?: number;
          dry_run: boolean;
          ended_at?: string | null;
          id?: never;
          listing_capacity: number;
          mode?: string;
          started_at?: string;
          uploads_destroyed?: number;
          uploads_kept?: number;
          uploads_listed?: number;
          uploads_undestroyed?: number;
        };
        Update: {
          blocked?: boolean;
          complete?: boolean;
          copies_destroyed?: number;
          copies_kept?: number;
          copies_listed?: number;
          copies_undestroyed?: number;
          dry_run?: boolean;
          ended_at?: string | null;
          id?: never;
          listing_capacity?: number;
          mode?: string;
          started_at?: string;
          uploads_destroyed?: number;
          uploads_kept?: number;
          uploads_listed?: number;
          uploads_undestroyed?: number;
        };
        Relationships: [];
      };
      submission_rate_limits: {
        Row: {
          submission_count: number;
          user_id: string;
          window_started_at: string;
        };
        ComputedFields: never;
        Insert: {
          submission_count?: number;
          user_id: string;
          window_started_at: string;
        };
        Update: {
          submission_count?: number;
          user_id?: string;
          window_started_at?: string;
        };
        Relationships: [];
      };
      submissions_assets: {
        Row: {
          content_submission_id: number;
          duration_seconds: number | null;
          height: number;
          id: number;
          mime_type: string | null;
          source_receipt: Json | null;
          url: string;
          width: number;
        };
        ComputedFields: never;
        Insert: {
          content_submission_id: number;
          duration_seconds?: number | null;
          height: number;
          id?: never;
          mime_type?: string | null;
          source_receipt?: Json | null;
          url: string;
          width: number;
        };
        Update: {
          content_submission_id?: number;
          duration_seconds?: number | null;
          height?: number;
          id?: never;
          mime_type?: string | null;
          source_receipt?: Json | null;
          url?: string;
          width?: number;
        };
        Relationships: [
          {
            foreignKeyName: "submissions_assets_content_submission_id_fkey";
            columns: ["content_submission_id"];
            isOneToOne: false;
            referencedRelation: "content_submissions";
            referencedColumns: ["id"];
          },
        ];
      };
    };
    Views: {
      [_ in never]: never;
    };
    Functions: {
      add_admin_submission_asset_once: {
        Args: { p_asset: Json; p_submission_id: number };
        Returns: {
          height: number;
          id: number;
          outcome: string;
          url: string;
          width: number;
        }[];
      };
      add_submission_assets: {
        Args: { p_assets: Json; p_submission_id: number };
        Returns: {
          height: number;
          id: number;
          outcome: string;
          url: string;
          width: number;
        }[];
      };
      admin_create_submission: {
        Args: {
          p_client_submission_id: string;
          p_input: Json;
          p_user_id: string;
        };
        Returns: {
          outcome: string;
          submission_id: number;
        }[];
      };
      apply_external_event_submission: {
        Args: {
          p_acknowledge_current_source?: boolean;
          p_event_version_token: string;
          p_expected_source_hash?: string;
          p_groups_to_apply: (string)[];
          p_handled_by: string;
          p_submission_id: number;
          p_submission_version_token: string;
          p_target_event_id: number;
        };
        Returns: {
          event_id: number;
          outcome: string;
          pending_submission_id: number;
        }[];
      };
      claim_external_event_source_asset: {
        Args: { p_submission_id: number };
        Returns: {
          outcome: string;
          public_id: string;
        }[];
      };
      delete_submission_asset: {
        Args: { p_asset_id: number; p_submission_id: number };
        Returns: string;
      };
      find_admin_submission_asset: {
        Args: { p_receipt: Json; p_submission_id: number };
        Returns: {
          height: number;
          id: number;
          outcome: string;
          url: string;
          width: number;
        }[];
      };
      find_content_submission_replay: {
        Args: { p_client_submission_id: string; p_user_id: string };
        Returns: {
          outcome: string;
          submission_id: number;
        }[];
      };
      get_content_sync_cursor: {
        Args: Record<PropertyKey, never>;
        Returns: string;
      };
      ingest_external_event: {
        Args: {
          p_external_id: string;
          p_importer_user_id: string;
          p_metadata: Json;
          p_metadata_version: number;
          p_moderation_hash: string;
          p_normalization_version: number;
          p_normalized: Json;
          p_occurrence_key: string;
          p_provider: string;
          p_source_url: string;
        };
        Returns: {
          event_id: number;
          outcome: string;
          pending_created: boolean;
          pending_submission_id: number;
          record_id: number;
        }[];
      };
      is_ambiguous_managed_image_url: {
        Args: { p_url: string };
        Returns: boolean;
      };
      link_content_submission_to_event: {
        Args: {
          p_acknowledge_current_source?: boolean;
          p_expected_source_hash?: string;
          p_handled_by: string;
          p_submission_id: number;
          p_target_event_id: number;
        };
        Returns: {
          event_id: number;
          outcome: string;
          pending_submission_id: number;
        }[];
      };
      managed_image_public_id: { Args: { p_url: string }; Returns: string };
      promote_content_submission: {
        Args: {
          p_acknowledge_current_source?: boolean;
          p_expected_source_hash?: string;
          p_handled_by: string;
          p_submission_id: number;
          p_target: string;
        };
        Returns: {
          entity_id: number;
          outcome: string;
          target_type: string;
        }[];
      };
      recoverable_external_event_images: {
        Args: { p_limit: number };
        Returns: {
          public_id: string;
        }[];
      };
      reject_external_event_submission: {
        Args: {
          p_acknowledge_current_source?: boolean;
          p_expected_source_hash?: string;
          p_handled_by: string;
          p_ignore_source?: boolean;
          p_submission_id: number;
        };
        Returns: {
          outcome: string;
          pending_submission_id: number;
        }[];
      };
      reserve_submission_copies: {
        Args: { p_images: number; p_user_id: string };
        Returns: {
          outcome: string;
          reservation_id: number;
        }[];
      };
      set_source_ignored: {
        Args: { p_external_event_record_id: number; p_ignored?: boolean };
        Returns: {
          outcome: string;
          pending_submission_id: number;
        }[];
      };
      submit_content: {
        Args: {
          p_address: string;
          p_all_day?: boolean;
          p_assets: Json;
          p_category: Database["public"]["Enums"]["content_category"];
          p_city: string;
          p_client_submission_id: string;
          p_description: string;
          p_description_delta: Json;
          p_end_date: string;
          p_latitude: number;
          p_longitude: number;
          p_name: string;
          p_start_date: string;
          p_user_id: string;
        };
        Returns: {
          outcome: string;
          submission_id: number;
        }[];
      };
      unreferenced_submission_images: {
        Args: { p_images: Json };
        Returns: {
          public_id: string;
        }[];
      };
    };
    Enums: {
      content_category:
        | "unknown"
        | "nature"
        | "history"
        | "folklore"
        | "food"
        | "allure"
        | "experience";
      submission_status: "pending" | "accepted" | "rejected";
    };
    CompositeTypes: {
      [_ in never]: never;
    };
  };
};

type DatabaseWithoutInternals = Omit<Database, "__InternalSupabase">;

type DefaultSchema =
  DatabaseWithoutInternals[Extract<keyof Database, "public">];

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  } ? keyof (
      & DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]][
        "Tables"
      ]
      & DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]][
        "Views"
      ]
    )
    : never = never,
> = DefaultSchemaTableNameOrOptions extends
  { schema: keyof DatabaseWithoutInternals } ? (
    & DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]][
      "Tables"
    ]
    & DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]][
      "Views"
    ]
  )[TableName] extends {
    Row: infer R;
  } ? R
  : never
  : DefaultSchemaTableNameOrOptions extends
    keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    ? (DefaultSchema["Tables"] & DefaultSchema["Views"])[
      DefaultSchemaTableNameOrOptions
    ] extends {
      Row: infer R;
    } ? R
    : never
  : never;

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  } ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]][
      "Tables"
    ]
    : never = never,
> = DefaultSchemaTableNameOrOptions extends
  { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]][
    "Tables"
  ][TableName] extends {
    Insert: infer I;
  } ? I
  : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
      Insert: infer I;
    } ? I
    : never
  : never;

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  } ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]][
      "Tables"
    ]
    : never = never,
> = DefaultSchemaTableNameOrOptions extends
  { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]][
    "Tables"
  ][TableName] extends {
    Update: infer U;
  } ? U
  : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
      Update: infer U;
    } ? U
    : never
  : never;

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  } ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]][
      "Enums"
    ]
    : never = never,
> = DefaultSchemaEnumNameOrOptions extends
  { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][
    EnumName
  ]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
    ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
  : never;

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  } ? keyof DatabaseWithoutInternals[
      PublicCompositeTypeNameOrOptions["schema"]
    ]["CompositeTypes"]
    : never = never,
> = PublicCompositeTypeNameOrOptions extends
  { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]][
    "CompositeTypes"
  ][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends
    keyof DefaultSchema["CompositeTypes"]
    ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
  : never;

export const Constants = {
  graphql_public: {
    Enums: {},
  },
  public: {
    Enums: {
      content_category: [
        "unknown",
        "nature",
        "history",
        "folklore",
        "food",
        "allure",
        "experience",
      ],
      submission_status: ["pending", "accepted", "rejected"],
    },
  },
} as const;
