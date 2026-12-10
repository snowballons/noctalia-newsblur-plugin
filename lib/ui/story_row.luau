--!nonstrict
-- lib/ui/story_row.luau
-- One two-line row: unread dot, title, feed and relative time, saved and Focus
-- markers. Read rows stay in the page with a dimmed style so triage does not
-- jump the selection.
local theme = require("./theme.luau")

local M = {}

local function metaText(story)
	local feed = story.feedTitle or "NewsBlur"
	if type(story.relative) == "string" and story.relative ~= "" then
		return feed .. " · " .. story.relative
	end
	return feed
end

function M.render(story, selected, onSelect)
	local rowFill = selected and "surface_container_high" or nil
	local titleColor = story.read and theme.muted or theme.text

	return ui.column({
		key = "story:" .. tostring(story.hash),
		gap = 2,
		paddingV = 6,
		paddingH = 8,
		radius = theme.rowRadius,
		fill = rowFill,
		onClick = function()
			onSelect(story)
		end,
	}, {
		ui.row({ gap = 6, align = "start" }, {
			ui.box({
				width = 6,
				height = 6,
				radius = 3,
				fill = story.read and "outline" or "primary",
			}),
			ui.label({
				text = story.title,
				fontSize = theme.titleSize,
				fontWeight = story.read and "normal" or "medium",
				color = titleColor,
				maxLines = 2,
				flexGrow = 1,
			}),
			story.starred and ui.glyph({ name = "bookmark-filled", size = 12, color = theme.primary }),
			story.score ~= nil and story.score > 0 and ui.glyph({ name = "bolt", size = 12, color = theme.primary }),
		}),
		ui.label({
			text = metaText(story),
			fontSize = theme.metaSize,
			color = theme.muted,
			maxLines = 1,
		}),
	})
end

return M
