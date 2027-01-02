std = "lua51"
max_line_length = 140
unused_args = false
exclude_files = { ".github", "SilvermystSmugglers/Libs" }
files["tests"] = { globals = { "loadfile" } }
globals = { "SilvermystSmugglersDB", "SilvermystLocalePinMixin", "SLASH_SILVERMYSTSMUGGLERS1", "SLASH_SILVERMYSTSMUGGLERS2", "SlashCmdList" }
read_globals = {
    "ButtonFrameTemplate_HideButtonBar", "ButtonFrameTemplate_HidePortrait", "ERR_GUILD_JOIN_S", "HideUIPanel",
    "GetGuildEventInfo", "GetNumGuildEvents", "GetNumGuildNews", "QueryGuildEventLog",
    "C_Club", "C_SpecializationInfo", "C_Traits", "Constants", "CreateMacro", "GetClassInfo", "GetFileIDFromPath",
    "GetMacroIndexByName", "GetNumMacros", "GetProfessionInfo", "GetProfessions", "PickupMacro",
    "AutoLootMailItem", "C_Container", "C_Cursor", "C_Item", "ClearCursor", "GetInboxHeaderInfo", "GetInboxItem", "GetInboxNumItems",
    "GetInventoryItemID", "GetSendMailItem", "GetTradePlayerItemInfo", "ItemLocation", "SendMail", "TakeInboxItem",
    "TooltipDataProcessor", "TradeFrameRecipientNameText",
    "LibStub", "PlaySound", "SOUNDKIT",
    "RAID_CLASS_COLORS", "Settings", "SettingsPanel", "UnitClass",
    "AddonCompartmentFrame", "BackdropTemplateMixin", "C_AddOns", "C_ChatInfo", "C_GuildInfo", "C_Map", "C_QuestLog", "C_Timer",
    "CanEditOfficerNote", "CinematicDB", "CreateColor", "CreateFrame", "CreateFromMixins", "CreateVector2D", "DEFAULT_CHAT_FRAME",
    "Enum", "FadingFrame_Show", "GameTooltip", "GetBuildInfo", "GetCursorPosition", "GetGuildBankMoney",
    "BuyGuildBankTab", "GetGuildBankMoneyTransaction", "GetGuildBankTabCost", "GetNumGuildBankTabs", "GetGuildInfo", "GetGuildRosterInfo", "GetInstanceInfo", "GetNumGroupMembers",
    "GetNumGuildBankMoneyTransactions", "GetNumGuildMembers", "GetQuestID", "GetRealZoneText", "GetServerTime", "GetTime",
    "GetTitleText", "GuildRoster", "InCombatLockdown", "IsAddOnLoaded", "IsGuildLeader", "IsInGuild", "IsInInstance", "IsInRaid",
    "MAX_GUILDBANK_TABS", "MapCanvasDataProviderMixin", "MapCanvasPinMixin", "Mixin", "OpenWorldMap", "QueryGuildBankLog",
    "STANDARD_TEXT_FONT", "SubZoneTextFrame", "SubZoneTextString", "UIParent", "UISpecialFrames", "UnitAffectingCombat", "UnitName",
    "UnitOnTaxi", "WorldMapFrame", "ZoneTextFrame", "ZoneTextString", "date", "geterrorhandler", "hooksecurefunc",
    "issecretvalue", "time", "tinsert",
}
