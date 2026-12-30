import 'package:flutter/painting.dart';

/// Official 110-role functional RBAC catalog for CineAniPlex (mirrors Worker `src/lib/roles.ts`).
class RoleDef {
  const RoleDef(this.id, this.label, this.category, this.hex, this.rank, [this.permissions = const []]);
  final String id;
  final String label;
  final String category;
  final String hex;
  final int rank;
  final List<String> permissions;

  Color get color {
    final clean = hex.replaceAll('#', '');
    final v = int.tryParse(clean, radix: 16);
    return v == null || clean.length != 6 ? const Color(0xFF94A3B8) : Color(0xFF000000 | v);
  }
}

abstract final class CineRoles {
  static const developerEmail = 'bintangdwisyahputra952@gmail.com';
  static const developerUsername = 'xarion_dev';

  static bool isDeveloperIdentity(String email, String username) =>
      email.trim().toLowerCase() == developerEmail || username.trim().toLowerCase() == developerUsername;

  static const List<RoleDef> all = [
    // ── 1. Core Staff & Developer (15) ──
    RoleDef('developer', 'Developer', 'staff', '#FF2E43', 100, ['*']),
    RoleDef('founder', 'Founder', 'staff', '#F59E0B', 99, ['*']),
    RoleDef('owner', 'Owner', 'staff', '#EF4444', 98, ['*']),
    RoleDef('co_owner', 'Co-Owner', 'staff', '#F97316', 95, ['bypass_party_age', 'manage_roles', 'manage_account_age', 'manage_users', 'manage_rooms', 'manage_updates', 'custom_room_code', 'premium_features']),
    RoleDef('super_admin', 'Super Admin', 'staff', '#EC4899', 92, ['bypass_party_age', 'manage_roles', 'manage_account_age', 'manage_users', 'manage_rooms', 'manage_updates', 'custom_room_code', 'premium_features']),
    RoleDef('head_admin', 'Head Admin', 'staff', '#D946EF', 88, ['bypass_party_age', 'manage_account_age', 'manage_users', 'manage_rooms', 'manage_updates', 'custom_room_code', 'premium_features']),
    RoleDef('admin', 'Admin', 'staff', '#A855F7', 85, ['bypass_party_age', 'manage_account_age', 'manage_users', 'manage_rooms', 'custom_room_code', 'premium_features']),
    RoleDef('senior_mod', 'Senior Mod', 'staff', '#6366F1', 75, ['bypass_party_age', 'manage_rooms', 'manage_users', 'custom_room_code']),
    RoleDef('moderator', 'Moderator', 'staff', '#3B82F6', 70, ['bypass_party_age', 'manage_rooms', 'custom_room_code']),
    RoleDef('helper', 'Community Helper', 'staff', '#0EA5E9', 60, ['custom_room_code']),
    RoleDef('security_lead', 'Security Lead', 'staff', '#14B8A6', 82, ['bypass_party_age', 'manage_users', 'manage_rooms', 'custom_room_code']),
    RoleDef('release_manager', 'Release Manager', 'staff', '#22D3EE', 80, ['bypass_party_age', 'manage_updates', 'custom_room_code']),
    RoleDef('plugin_curator', 'Plugin Curator', 'staff', '#10B981', 68, ['custom_room_code', 'premium_features']),
    RoleDef('party_architect', 'Party Architect', 'staff', '#84CC16', 66, ['bypass_party_age', 'manage_rooms', 'custom_room_code']),
    RoleDef('support_lead', 'Support Lead', 'staff', '#06B6D4', 65, ['bypass_party_age', 'manage_users', 'custom_room_code']),

    // ── 2. Premium & VIP Tiers (12) ──
    RoleDef('cine_god', 'CineGod', 'vip', '#FFD700', 55, ['premium_features', 'custom_room_code']),
    RoleDef('ultra_vip', 'Ultra VIP', 'vip', '#FBBF24', 52, ['premium_features', 'custom_room_code']),
    RoleDef('vip_platinum', 'VIP Platinum', 'vip', '#E2E8F0', 50, ['premium_features', 'custom_room_code']),
    RoleDef('vip_gold', 'VIP Gold', 'vip', '#F59E0B', 48, ['premium_features', 'custom_room_code']),
    RoleDef('vip_silver', 'VIP Silver', 'vip', '#94A3B8', 45, ['premium_features']),
    RoleDef('premium_lifetime', 'Premium Lifetime', 'vip', '#FB7185', 49, ['premium_features', 'custom_room_code']),
    RoleDef('premium_pro', 'Premium Pro', 'vip', '#F43F5E', 44, ['premium_features', 'custom_room_code']),
    RoleDef('premium_plus', 'Premium+', 'vip', '#E11D48', 42, ['premium_features']),
    RoleDef('patron', 'Patron', 'vip', '#F97316', 41, ['premium_features']),
    RoleDef('sponsor', 'Sponsor', 'vip', '#FB923C', 40, ['premium_features', 'custom_room_code']),
    RoleDef('booster', 'Server Booster', 'vip', '#C084FC', 38, ['premium_features']),
    RoleDef('early_supporter', 'Early Supporter', 'vip', '#38BDF8', 37, ['premium_features']),

    // ── 3. Testers & Builders (13) ──
    RoleDef('alpha_tester', 'Alpha Tester', 'builder', '#2DD4BF', 35, ['premium_features', 'custom_room_code']),
    RoleDef('beta_tester', 'Beta Tester', 'builder', '#34D399', 33, ['custom_room_code']),
    RoleDef('tv_tester', 'TV Tester', 'builder', '#4ADE80', 32),
    RoleDef('bug_hunter', 'Bug Hunter', 'builder', '#A3E635', 34, ['custom_room_code']),
    RoleDef('plugin_author', 'Plugin Author', 'builder', '#22C55E', 36, ['premium_features', 'custom_room_code']),
    RoleDef('theme_designer', 'Theme Designer', 'builder', '#E879F9', 35),
    RoleDef('subtitle_syncer', 'Subtitle Syncer', 'builder', '#818CF8', 31),
    RoleDef('translator_id', 'Translator (ID)', 'builder', '#F87171', 30),
    RoleDef('translator_en', 'Translator (EN)', 'builder', '#60A5FA', 30),
    RoleDef('translator_jp', 'Translator (JP)', 'builder', '#F472B6', 30),
    RoleDef('translator_es', 'Translator (ES)', 'builder', '#FBBF24', 30),
    RoleDef('translator_ar', 'Translator (AR)', 'builder', '#34D399', 30),
    RoleDef('docs_writer', 'Docs Writer', 'builder', '#A78BFA', 30),

    // ── 4. Community & Party (15) ──
    RoleDef('party_host_pro', 'Party Host Pro', 'party', '#FF6B6B', 29, ['custom_room_code']),
    RoleDef('lounge_keeper', 'Lounge Keeper', 'party', '#4ECDC4', 28),
    RoleDef('voice_star', 'Voice Star', 'party', '#45B7D1', 27),
    RoleDef('watch_marathoner', 'Watch Marathoner', 'party', '#96CEB4', 26),
    RoleDef('dj_master', 'DJ Master', 'party', '#DDA0DD', 26),
    RoleDef('night_owl', 'Night Owl', 'party', '#6366F1', 22),
    RoleDef('social_butterfly', 'Social Butterfly', 'party', '#F472B6', 22),
    RoleDef('community_guide', 'Community Guide', 'party', '#2DD4BF', 25),
    RoleDef('event_host', 'Event Host', 'party', '#FB923C', 27, ['custom_room_code']),
    RoleDef('quiz_champion', 'Quiz Champion', 'party', '#FACC15', 24),
    RoleDef('top_chatter', 'Top Chatter', 'party', '#38BDF8', 23),
    RoleDef('friendly_face', 'Friendly Face', 'party', '#4ADE80', 20),
    RoleDef('verified_member', 'Verified', 'party', '#3B82F6', 28),
    RoleDef('trusted_member', 'Trusted Member', 'party', '#10B981', 24),
    RoleDef('veteran', 'Veteran', 'party', '#F59E0B', 25),

    // ── 5. Genre & Fandom (25) ──
    RoleDef('anime_otaku', 'Anime Otaku', 'genre', '#FF2E63', 15),
    RoleDef('shonen_fan', 'Shonen Fan', 'genre', '#F97316', 12),
    RoleDef('seinen_critic', 'Seinen Critic', 'genre', '#64748B', 12),
    RoleDef('isekai_traveler', 'Isekai Traveler', 'genre', '#8B5CF6', 12),
    RoleDef('mecha_pilot', 'Mecha Pilot', 'genre', '#06B6D4', 12),
    RoleDef('slice_of_life', 'Slice of Life', 'genre', '#86EFAC', 12),
    RoleDef('cinephile', 'Cinephile', 'genre', '#EAB308', 15),
    RoleDef('sci_fi_explorer', 'Sci-Fi Explorer', 'genre', '#22D3EE', 12),
    RoleDef('horror_survivor', 'Horror Survivor', 'genre', '#991B1B', 12),
    RoleDef('thriller_sleuth', 'Thriller Sleuth', 'genre', '#475569', 12),
    RoleDef('fantasy_mage', 'Fantasy Mage', 'genre', '#A855F7', 12),
    RoleDef('action_hero', 'Action Hero', 'genre', '#EF4444', 12),
    RoleDef('romcom_lover', 'Rom-Com Lover', 'genre', '#F472B6', 12),
    RoleDef('kdrama_addict', 'K-Drama Addict', 'genre', '#FB7185', 12),
    RoleDef('jdrama_fan', 'J-Drama Fan', 'genre', '#F59E0B', 12),
    RoleDef('cdrama_fan', 'C-Drama Fan', 'genre', '#DC2626', 12),
    RoleDef('shorts_binger', 'Shorts Binger', 'genre', '#EC4899', 14),
    RoleDef('manga_reader', 'Manga Reader', 'genre', '#10B981', 12),
    RoleDef('light_novel_sage', 'Light Novel Sage', 'genre', '#6366F1', 12),
    RoleDef('audiobook_listener', 'Audiobook Fan', 'genre', '#0EA5E9', 12),
    RoleDef('live_tv_fan', 'Live TV Fan', 'genre', '#14B8A6', 12),
    RoleDef('retro_classic', 'Retro Classic', 'genre', '#D97706', 12),
    RoleDef('indie_buff', 'Indie Film Buff', 'genre', '#84CC16', 12),
    RoleDef('documentary_nerd', 'Documentary Nerd', 'genre', '#78716C', 12),
    RoleDef('music_lover', 'Music Lover', 'genre', '#C084FC', 12),

    // ── 6. Watch Milestones (12) ──
    RoleDef('hours_10', '10h Watched', 'milestone', '#94A3B8', 10),
    RoleDef('hours_50', '50h Watched', 'milestone', '#60A5FA', 11),
    RoleDef('hours_100', '100h Watched', 'milestone', '#34D399', 13),
    RoleDef('hours_500', '500h Watched', 'milestone', '#A78BFA', 16),
    RoleDef('hours_1000', '1,000h Legend', 'milestone', '#FBBF24', 19, ['custom_room_code']),
    RoleDef('movies_100', '100 Movies', 'milestone', '#F87171', 15),
    RoleDef('episodes_500', '500 Episodes', 'milestone', '#22D3EE', 15),
    RoleDef('episodes_1000', '1,000 Episodes', 'milestone', '#E879F9', 18),
    RoleDef('anime_100', '100 Anime', 'milestone', '#FF2E63', 16),
    RoleDef('streak_7d', '7-Day Streak', 'milestone', '#FB923C', 12),
    RoleDef('streak_30d', '30-Day Streak', 'milestone', '#F59E0B', 15),
    RoleDef('streak_365d', '365-Day Streak', 'milestone', '#FFD700', 21, ['custom_room_code']),

    // ── 7. Regional & Seasonal Events (18) ──
    RoleDef('id_community', 'Indonesia', 'regional', '#EF4444', 8),
    RoleDef('sea_crew', 'SEA Crew', 'regional', '#14B8A6', 8),
    RoleDef('jp_crew', 'Japan Crew', 'regional', '#F472B6', 8),
    RoleDef('kr_crew', 'Korea Crew', 'regional', '#3B82F6', 8),
    RoleDef('us_crew', 'Americas Crew', 'regional', '#6366F1', 8),
    RoleDef('eu_crew', 'Europe Crew', 'regional', '#0EA5E9', 8),
    RoleDef('latam_crew', 'LATAM Crew', 'regional', '#F59E0B', 8),
    RoleDef('mena_crew', 'MENA Crew', 'regional', '#10B981', 8),
    RoleDef('launch_2026', 'Launch 2026', 'event', '#FF2E43', 18),
    RoleDef('new_year_2027', 'New Year 2027', 'event', '#FBBF24', 15),
    RoleDef('summer_fest', 'Summer Fest', 'event', '#FB923C', 12),
    RoleDef('autumn_fest', 'Autumn Fest', 'event', '#D97706', 12),
    RoleDef('winter_fest', 'Winter Fest', 'event', '#38BDF8', 12),
    RoleDef('ramadan_special', 'Ramadan Special', 'event', '#34D399', 14),
    RoleDef('halloween_special', 'Halloween', 'event', '#F97316', 12),
    RoleDef('anniversary_vip', 'Anniversary VIP', 'event', '#E879F9', 20, ['premium_features']),
    RoleDef('xarion_circle', 'Xarion Circle', 'event', '#FF2E43', 46, ['premium_features', 'custom_room_code']),
    RoleDef('cineaniplex_legend', 'CineAniPlex Legend', 'event', '#FFD700', 54, ['premium_features', 'custom_room_code']),
  ];

  static final Map<String, RoleDef> _map = {for (final r in all) r.id: r};

  static RoleDef? byId(String id) => _map[id.trim().toLowerCase()];
}
