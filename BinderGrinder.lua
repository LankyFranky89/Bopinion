-- BinderGrinder: warns about Bind on Pickup results before crafting.
-- Red "BoP" / green "BoE" tags in the recipe list, and a confirm popup on Create for BoP.
-- Supports the classic TradeSkillFrame, the classic CraftFrame (Enchanting) and the modern ProfessionsFrame.

local ADDON = ...
local BG = CreateFrame("Frame")
BinderGrinderDB = BinderGrinderDB or {}

local DEFAULTS = { tags = true, boe = true, confirm = true }

local RED   = "|cffff3030"
local GREEN = "|cff40ff40"
local GREY  = "|cffaaaaaa"

------------------------------------------------------------
-- Bind detection
------------------------------------------------------------
-- returns "BOP", "BOE", "BOU", "NONE" or nil (unknown yet / no item)
local cache = {}

local GetItemInfoFn = (C_Item and C_Item.GetItemInfo) or GetItemInfo

local scanTip
local function TooltipBind(link)
  local lines
  if C_TooltipInfo and C_TooltipInfo.GetHyperlink then
    local ok, data = pcall(C_TooltipInfo.GetHyperlink, link)
    if ok and data and data.lines then
      lines = {}
      for _, l in ipairs(data.lines) do lines[#lines + 1] = l.leftText end
    end
  end
  if not lines then
    if not scanTip then
      scanTip = CreateFrame("GameTooltip", "BinderGrinderScanTip", nil, "GameTooltipTemplate")
      scanTip:SetOwner(WorldFrame, "ANCHOR_NONE")
    end
    scanTip:ClearLines()
    pcall(scanTip.SetHyperlink, scanTip, link)
    lines = {}
    for i = 2, math.min(scanTip:NumLines(), 6) do
      local fs = _G["BinderGrinderScanTipTextLeft" .. i]
      lines[#lines + 1] = fs and fs:GetText()
    end
  end
  for _, t in ipairs(lines) do
    if t == ITEM_BIND_ON_PICKUP or t == ITEM_SOULBOUND then return "BOP" end
    if t == ITEM_BIND_ON_EQUIP then return "BOE" end
    if t == ITEM_BIND_ON_USE then return "BOU" end
  end
  return nil
end

local function BindOf(link)
  if not link then return nil end
  local id = tonumber(link:match("item:(%d+)"))
  if not id then return nil end -- enchant spell with no item (e.g. Enchant Chest) never binds
  if cache[id] then return cache[id] end
  local name, _, _, _, _, _, _, _, _, _, _, _, _, bindType = GetItemInfoFn(link)
  if not name then return nil end -- not cached yet; GET_ITEM_INFO_RECEIVED will refresh
  local r
  if bindType == 1 or bindType == 4 then r = "BOP"
  elseif bindType == 2 then r = "BOE"
  elseif bindType == 3 then r = "BOU"
  elseif bindType == 0 then r = "NONE"
  else r = TooltipBind(link) or "NONE" end
  cache[id] = r
  return r
end

local function TagText(bind)
  if bind == "BOP" then return RED .. "BoP|r" end
  if not BinderGrinderDB.boe then return "" end
  if bind == "BOE" then return GREEN .. "BoE|r" end
  if bind == "BOU" then return GREEN .. "BoU|r" end
  return ""
end

local function SetTag(button, bind)
  if not button.bgTag then
    local fs = button:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    fs:SetPoint("RIGHT", button, "RIGHT", -4, 0)
    button.bgTag = fs
  end
  if BinderGrinderDB.tags and bind then
    button.bgTag:SetText(TagText(bind))
    button.bgTag:Show()
  else
    button.bgTag:Hide()
  end
end

-- Put the tag right after the recipe name (and its "[8]" count, if shown) instead of on top of it.
-- Finds the right edge of every visible text on the row (name, "[8]" count, etc.)
-- and places the tag after the last one.
local function CollectRight(frame, tag, best, depth)
  for _, r in ipairs({ frame:GetRegions() }) do
    if r ~= tag and r.GetObjectType and r:GetObjectType() == "FontString" and r:IsShown() then
      local t, l = r:GetText(), r:GetLeft()
      if t and t ~= "" and l then
        local just = r:GetJustifyH()
        local right
        if just == "RIGHT" then right = r:GetRight()
        elseif just == "CENTER" then right = (l + (r:GetRight() or l)) / 2 + r:GetStringWidth() / 2
        else right = l + r:GetStringWidth() end
        if right and right > best then best = right end
      end
    end
  end
  if depth < 2 then
    for _, c in ipairs({ frame:GetChildren() }) do
      if c:IsShown() then best = CollectRight(c, tag, best, depth + 1) end
    end
  end
  return best
end

local function PlaceTag(button)
  local tag = button.bgTag
  if not tag or not tag:IsShown() then return end
  local left = button:GetLeft()
  if not left then return end
  local right = CollectRight(button, tag, left, 0)
  tag:ClearAllPoints()
  tag:SetPoint("LEFT", button, "LEFT", right - left + 4, 0)
end

------------------------------------------------------------
-- Confirm popup
------------------------------------------------------------
StaticPopupDialogs["BINDERGRINDER_CONFIRM"] = {
  text = RED .. "BIND ON PICKUP|r\n\n%s\n\nwill be soulbound to you and can't be traded or sold on the AH.\nCraft it anyway?",
  button1 = "Craft",
  button2 = CANCEL,
  OnAccept = function(self, data) if data and data.go then data.go() end end,
  timeout = 0, whileDead = true, hideOnEscape = true, showAlert = true,
  preferredIndex = 3,
}

-- Wrap a button's OnClick so BoP results ask first. Shift-click skips the question.
local function GuardButton(button, getLink)
  if not button or button.bgGuarded then return end
  button.bgGuarded = true
  local orig = button:GetScript("OnClick")
  button:SetScript("OnClick", function(self, ...)
    local args = { ... }
    local go = function() if orig then orig(self, unpack(args)) end end
    if not BinderGrinderDB.confirm or IsShiftKeyDown() then return go() end
    local ok, link = pcall(getLink)
    if ok and link and BindOf(link) == "BOP" then
      StaticPopup_Show("BINDERGRINDER_CONFIRM", link, nil, { go = go })
    else
      go()
    end
  end)
end

------------------------------------------------------------
-- Classic TradeSkillFrame
------------------------------------------------------------
local function UpdateTradeSkill()
  local n = TRADE_SKILLS_DISPLAYED or 8
  for i = 1, n do
    local b = _G["TradeSkillSkill" .. i]
    if b and b:IsShown() then
      local idx = b:GetID()
      local _, kind = GetTradeSkillInfo(idx)
      if kind == "header" or kind == "subheader" then SetTag(b, nil)
      else
        SetTag(b, BindOf(GetTradeSkillItemLink(idx)))
        PlaceTag(b)
      end
    elseif b and b.bgTag then b.bgTag:Hide() end
  end
end

local function HookTradeSkill()
  if not TradeSkillFrame or BG.tsHooked then return end
  BG.tsHooked = true
  if TradeSkillFrame_Update then hooksecurefunc("TradeSkillFrame_Update", UpdateTradeSkill) end
  local sel = function() return GetTradeSkillItemLink(GetTradeSkillSelectionIndex()) end
  GuardButton(TradeSkillCreateButton, sel)
  GuardButton(TradeSkillCreateAllButton, sel)
end

------------------------------------------------------------
-- Classic CraftFrame (Enchanting / Beast Training)
------------------------------------------------------------
local function UpdateCraft()
  local n = CRAFTS_DISPLAYED or 8
  for i = 1, n do
    local b = _G["Craft" .. i]
    if b and b:IsShown() then
      local idx = b:GetID()
      local _, _, kind = GetCraftInfo(idx)
      if kind == "header" then SetTag(b, nil)
      else
        SetTag(b, BindOf(GetCraftItemLink(idx)))
        PlaceTag(b)
      end
    elseif b and b.bgTag then b.bgTag:Hide() end
  end
end

local function HookCraft()
  if not CraftFrame or BG.craftHooked then return end
  BG.craftHooked = true
  if CraftFrame_Update then hooksecurefunc("CraftFrame_Update", UpdateCraft) end
  GuardButton(CraftCreateButton, function() return GetCraftItemLink(GetCraftSelectionIndex()) end)
end

------------------------------------------------------------
-- Modern ProfessionsFrame
------------------------------------------------------------
local function RecipeLink(recipeID)
  if not recipeID or not C_TradeSkillUI then return nil end
  if C_TradeSkillUI.GetRecipeOutputItemData then
    local ok, d = pcall(C_TradeSkillUI.GetRecipeOutputItemData, recipeID)
    if ok and d then
      if d.hyperlink then return d.hyperlink end
      if d.itemID then return select(2, GetItemInfoFn(d.itemID)) or ("item:" .. d.itemID) end
    end
  end
  if C_TradeSkillUI.GetRecipeItemLink then
    local ok, l = pcall(C_TradeSkillUI.GetRecipeItemLink, recipeID)
    if ok then return l end
  end
end

local function UpdateProfessions()
  local list = ProfessionsFrame and ProfessionsFrame.CraftingPage and ProfessionsFrame.CraftingPage.RecipeList
  local box = list and list.ScrollBox
  if not box or not box.ForEachFrame then return end
  box:ForEachFrame(function(frame)
    local ed = frame.GetElementData and frame:GetElementData()
    local data = ed and ed.GetData and ed:GetData()
    local info = data and data.recipeInfo
    if info and info.recipeID then
      SetTag(frame, BindOf(RecipeLink(info.recipeID)))
      PlaceTag(frame)
    elseif frame.bgTag then frame.bgTag:Hide() end
  end)
end

local function HookProfessions()
  if not ProfessionsFrame or BG.profHooked then return end
  BG.profHooked = true
  local page = ProfessionsFrame.CraftingPage
  if not page then return end
  local box = page.RecipeList and page.RecipeList.ScrollBox
  if box and box.Update then hooksecurefunc(box, "Update", UpdateProfessions) end
  local cur = function()
    local f = page.SchematicForm
    local r = f and f.GetRecipeInfo and f:GetRecipeInfo()
    return r and RecipeLink(r.recipeID)
  end
  GuardButton(page.CreateButton, cur)
  GuardButton(page.CreateAllButton, cur)
end

------------------------------------------------------------
-- Events / slash
------------------------------------------------------------
local function RefreshAll()
  if TradeSkillFrame and TradeSkillFrame:IsShown() then UpdateTradeSkill() end
  if CraftFrame and CraftFrame:IsShown() then UpdateCraft() end
  if ProfessionsFrame and ProfessionsFrame:IsShown() then pcall(UpdateProfessions) end
end

local pending
BG:RegisterEvent("ADDON_LOADED")
BG:RegisterEvent("GET_ITEM_INFO_RECEIVED")
BG:SetScript("OnEvent", function(self, event, arg)
  if event == "ADDON_LOADED" then
    if arg == ADDON then
      for k, v in pairs(DEFAULTS) do if BinderGrinderDB[k] == nil then BinderGrinderDB[k] = v end end
    end
    pcall(HookTradeSkill); pcall(HookCraft); pcall(HookProfessions)
  elseif event == "GET_ITEM_INFO_RECEIVED" then
    if not pending then
      pending = true
      C_Timer.After(0.2, function() pending = nil; RefreshAll() end)
    end
  end
end)

SLASH_BINDERGRINDER1 = "/bg"
SLASH_BINDERGRINDER2 = "/bindergrinder"
SlashCmdList.BINDERGRINDER = function(msg)
  msg = (msg or ""):lower():match("^%s*(%S*)")
  local db = BinderGrinderDB
  local p = function(s) print("|cffff8040BinderGrinder|r: " .. s) end
  local onoff = function(v) return v and (GREEN .. "on|r") or (RED .. "off|r") end
  if msg == "tags" then db.tags = not db.tags; p("list tags " .. onoff(db.tags))
  elseif msg == "boe" then db.boe = not db.boe; p("green BoE tags " .. onoff(db.boe))
  elseif msg == "confirm" then db.confirm = not db.confirm; p("BoP confirm popup " .. onoff(db.confirm))
  else
    p("tags " .. onoff(db.tags) .. ", BoE tags " .. onoff(db.boe) .. ", confirm " .. onoff(db.confirm))
    p(GREY .. "/bg tags  |  /bg boe  |  /bg confirm  —  Shift-click Create to skip the popup|r")
  end
  RefreshAll()
end
