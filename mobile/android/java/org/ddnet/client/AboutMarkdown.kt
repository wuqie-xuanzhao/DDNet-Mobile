package org.ddnet.client

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

internal data class ReleaseNote(
	val version: String,
	val date: String,
	val body: String,
	val prerelease: Boolean = false,
)

internal sealed interface MarkdownBlock {
	data class RichText(val text: AnnotatedString) : MarkdownBlock
	data class CodeBlock(val code: String) : MarkdownBlock
	data class Table(val headers: List<String>, val rows: List<List<String>>) : MarkdownBlock
}

private val MarkdownTableSeparator = Regex("^\\|?\\s*:?-{2,}:?\\s*(\\|\\s*:?-{2,}:?\\s*)*\\|?$")

private fun splitMarkdownTableRow(line: String): List<String> {
	val trimmed = line.trim().removePrefix("|").removeSuffix("|")
	val cells = ArrayList<String>()
	val current = StringBuilder()
	var i = 0
	while(i < trimmed.length) {
		if(trimmed[i] == '\\' && i + 1 < trimmed.length && trimmed[i + 1] == '|') {
			current.append('|')
			i += 2
		} else if(trimmed[i] == '|') {
			cells.add(current.toString().trim())
			current.clear()
			i++
		} else {
			current.append(trimmed[i])
			i++
		}
	}
	cells.add(current.toString().trim())
	return cells
}

private fun normalizeTableRow(cells: List<String>, columns: Int): List<String> =
	List(columns) { idx -> cells.getOrElse(idx) { "" } }

internal fun parseMarkdownBlocks(
	markdown: String,
	accentColor: Color,
	codeBgColor: Color,
): List<MarkdownBlock> {
	val lines = markdown.replace("\r\n", "\n").lines()
	val blocks = ArrayList<MarkdownBlock>()
	val textBuffer = ArrayList<String>()

	fun flushText() {
		if(textBuffer.isEmpty()) return
		while(textBuffer.isNotEmpty() && textBuffer.first().isBlank()) textBuffer.removeAt(0)
		while(textBuffer.isNotEmpty() && textBuffer.last().isBlank()) textBuffer.removeAt(textBuffer.lastIndex)
		if(textBuffer.isNotEmpty()) {
			blocks.add(MarkdownBlock.RichText(renderMarkdownText(textBuffer.joinToString("\n"), accentColor, codeBgColor)))
		}
		textBuffer.clear()
	}

	var i = 0
	while(i < lines.size) {
		val trimmed = lines[i].trim()
		if(trimmed.startsWith("```")) {
			flushText()
			val codeLines = ArrayList<String>()
			i++
			while(i < lines.size && !lines[i].trim().startsWith("```")) {
				codeLines.add(lines[i])
				i++
			}
			blocks.add(MarkdownBlock.CodeBlock(codeLines.joinToString("\n")))
			if(i < lines.size) i++
			continue
		}
		if(i + 1 < lines.size && '|' in trimmed && MarkdownTableSeparator.matches(lines[i + 1].trim())) {
			val headers = splitMarkdownTableRow(lines[i])
			val sepCells = splitMarkdownTableRow(lines[i + 1])
			if(headers.isNotEmpty() && sepCells.isNotEmpty()) {
				flushText()
				val rows = ArrayList<List<String>>()
				i += 2
				while(i < lines.size && '|' in lines[i] && lines[i].trim().isNotEmpty()) {
					rows.add(normalizeTableRow(splitMarkdownTableRow(lines[i]), headers.size))
					i++
				}
				blocks.add(MarkdownBlock.Table(headers, rows))
				continue
			}
		}
		textBuffer.add(lines[i])
		i++
	}
	flushText()
	return blocks
}

@Composable
internal fun MarkdownContent(
	markdown: String,
	modifier: Modifier = Modifier,
	textColor: Color = MaterialTheme.colorScheme.onSurfaceVariant,
	textStyle: TextStyle = MaterialTheme.typography.bodySmall,
) {
	val primary = MaterialTheme.colorScheme.primary
	val codeBg = MaterialTheme.colorScheme.surfaceContainerHigh
	val blocks = remember(markdown, primary, codeBg) {
		parseMarkdownBlocks(markdown, primary, codeBg)
	}
	Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(8.dp)) {
		for(block in blocks) {
			when(block) {
				is MarkdownBlock.RichText -> Text(
					text = block.text,
					style = textStyle,
					color = textColor,
				)
				is MarkdownBlock.CodeBlock -> Surface(
					shape = MaterialTheme.shapes.small,
					color = codeBg,
					modifier = Modifier.fillMaxWidth(),
				) {
					Text(
						text = block.code,
						style = textStyle.copy(fontFamily = FontFamily.Monospace, fontSize = 11.5.sp),
						color = MaterialTheme.colorScheme.onSurface,
						modifier = Modifier.horizontalScroll(rememberScrollState()).padding(10.dp),
					)
				}
				is MarkdownBlock.Table -> if(!isArtifactTable(block)) MarkdownTableView(block, primary, codeBg, textStyle)
			}
		}
	}
}

private fun isArtifactTable(table: MarkdownBlock.Table): Boolean {
	val header = table.headers.joinToString(" ")
	val hasPlatform = header.contains("平台") || header.contains("Platform", ignoreCase = true)
	val hasArtifact = header.contains("构建产物") || header.contains("产物") ||
		header.contains("Artifact", ignoreCase = true)
	return hasPlatform && hasArtifact
}

@Composable
private fun MarkdownTableView(
	table: MarkdownBlock.Table,
	accentColor: Color,
	codeBgColor: Color,
	textStyle: TextStyle,
) {
	val dividerColor = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.65f)
	val headerBg = MaterialTheme.colorScheme.secondaryContainer.copy(alpha = 0.55f)
	val stripeBg = MaterialTheme.colorScheme.surfaceContainerHighest.copy(alpha = 0.35f)
	val colWidths = remember(table) {
		List(table.headers.size) { col ->
			val headerLen = table.headers[col].length
			val maxRowLen = table.rows.maxOfOrNull { row -> row.getOrElse(col) { "" }.length } ?: 0
			val chars = maxOf(headerLen, maxRowLen)
			(chars * 7.2f + 26f).coerceIn(76f, 200f).dp
		}
	}
	Surface(
		shape = MaterialTheme.shapes.medium,
		color = MaterialTheme.colorScheme.surface,
		border = BorderStroke(1.dp, dividerColor),
		modifier = Modifier.fillMaxWidth(),
	) {
		Box(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState())) {
			Column(Modifier.width(IntrinsicSize.Max)) {
				Row(
					modifier = Modifier.fillMaxWidth().height(IntrinsicSize.Min).background(headerBg),
					verticalAlignment = Alignment.CenterVertically,
				) {
					table.headers.forEachIndexed { colIndex, header ->
						if(colIndex > 0) Box(Modifier.width(1.dp).fillMaxHeight().background(dividerColor))
						val cellText = remember(header, accentColor, codeBgColor) {
							renderMarkdownText(header, accentColor, codeBgColor)
						}
						Text(
							text = cellText,
							style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold),
							color = MaterialTheme.colorScheme.onSecondaryContainer,
							modifier = Modifier
								.width(colWidths[colIndex])
								.padding(horizontal = 10.dp, vertical = 8.dp),
						)
					}
				}
				table.rows.forEachIndexed { rowIndex, row ->
					HorizontalDivider(color = dividerColor)
					Row(
						modifier = Modifier
							.fillMaxWidth()
							.height(IntrinsicSize.Min)
							.let { if(rowIndex % 2 == 1) it.background(stripeBg) else it },
						verticalAlignment = Alignment.CenterVertically,
					) {
						row.forEachIndexed { colIndex, cell ->
							if(colIndex > 0) Box(Modifier.width(1.dp).fillMaxHeight().background(dividerColor))
							val cellText = remember(cell, accentColor, codeBgColor) {
								renderMarkdownText(cell, accentColor, codeBgColor)
							}
							Text(
								text = cellText,
								style = textStyle,
								color = MaterialTheme.colorScheme.onSurfaceVariant,
								modifier = Modifier
									.width(colWidths.getOrElse(colIndex) { 100.dp })
									.padding(horizontal = 10.dp, vertical = 7.dp),
							)
						}
					}
				}
			}
		}
	}
}

@Composable
internal fun ChangelogScreen(
	notes: List<ReleaseNote>?,
	error: String,
	onRetry: () -> Unit,
	onBack: () -> Unit,
) {
	val expandedMap = remember(notes) {
		mutableStateMapOf<String, Boolean>().apply {
			notes?.firstOrNull()?.let { put(it.version, true) }
		}
	}
	val allExpanded = notes != null && notes.isNotEmpty() && notes.all { expandedMap[it.version] == true }
	Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
		BackTitleHeader(
			title = "更新日志",
			onBack = onBack,
			actions = if(notes != null && notes.isNotEmpty()) {
				{
					TextButton(onClick = {
						val target = !allExpanded
						notes.forEach { expandedMap[it.version] = target }
					}) {
						Text(if(allExpanded) "全部收起" else "全部展开")
					}
				}
			} else null,
		)
		when {
			notes == null && error.isNotEmpty() -> ErrorState(error, onRetry)
			notes == null -> LoadingState()
			notes.isEmpty() -> EmptyState("暂无更新日志", "未能从发布源获取到版本说明")
			else -> LazyColumn(
				modifier = Modifier.fillMaxSize(),
				contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 24.dp),
				verticalArrangement = Arrangement.spacedBy(12.dp),
			) {
				itemsIndexed(notes, key = { _, item -> item.version }) { index, note ->
					val expanded = expandedMap[note.version] == true
					ReleaseNoteCard(
						note = note,
						latest = index == 0,
						expanded = expanded,
						onToggle = { expandedMap[note.version] = !expanded },
					)
				}
			}
		}
	}
}

private fun firstSummaryLine(markdown: String): String =
	markdown.lineSequence()
		.map { it.trim().removePrefix("#").trim().removePrefix("-").removePrefix("*").trim() }
		.firstOrNull { it.isNotEmpty() && !it.startsWith("```") && !it.startsWith("|") && !it.startsWith("---") }
		.orEmpty()

@Composable
private fun ReleaseNoteCard(
	note: ReleaseNote,
	latest: Boolean,
	expanded: Boolean,
	onToggle: () -> Unit,
) {
	val summary = remember(note.body) { firstSummaryLine(note.body) }
	Surface(
		shape = MaterialTheme.shapes.large,
		color = MaterialTheme.colorScheme.surfaceContainerLow,
		modifier = Modifier.fillMaxWidth(),
	) {
		Column(Modifier.fillMaxWidth()) {
			Row(
				modifier = Modifier
					.fillMaxWidth()
					.clickable(onClick = onToggle)
					.padding(start = 16.dp, end = 12.dp, top = 14.dp, bottom = 14.dp),
				verticalAlignment = Alignment.CenterVertically,
				horizontalArrangement = Arrangement.spacedBy(12.dp),
			) {
				Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
					Row(
						verticalAlignment = Alignment.CenterVertically,
						horizontalArrangement = Arrangement.spacedBy(6.dp),
					) {
						Text(
							text = note.version,
							style = MaterialTheme.typography.titleMedium,
							maxLines = 1,
							overflow = TextOverflow.Ellipsis,
						)
						if(latest) {
							Text(
								text = "最新",
								style = MaterialTheme.typography.labelSmall,
								color = MaterialTheme.colorScheme.onPrimaryContainer,
								modifier = Modifier
									.clip(CircleShape)
									.background(MaterialTheme.colorScheme.primaryContainer)
									.padding(horizontal = 8.dp, vertical = 2.dp),
							)
						}
						if(note.prerelease) {
							Text(
								text = "预览",
								style = MaterialTheme.typography.labelSmall,
								color = MaterialTheme.colorScheme.onTertiaryContainer,
								modifier = Modifier
									.clip(CircleShape)
									.background(MaterialTheme.colorScheme.tertiaryContainer)
									.padding(horizontal = 8.dp, vertical = 2.dp),
							)
						}
					}
					val subtitle = buildString {
						if(note.date.isNotEmpty()) append(note.date)
						if(!expanded && summary.isNotEmpty()) {
							if(isNotEmpty()) append(" · ")
							append(summary)
						}
					}
					if(subtitle.isNotEmpty()) {
						Text(
							text = subtitle,
							style = MaterialTheme.typography.bodySmall,
							color = MaterialTheme.colorScheme.onSurfaceVariant,
							maxLines = 1,
							overflow = TextOverflow.Ellipsis,
						)
					}
				}
				FilledTonalButton(
					onClick = onToggle,
					contentPadding = PaddingValues(horizontal = 12.dp, vertical = 6.dp),
					modifier = Modifier.heightIn(min = 34.dp),
				) {
					Text(
						text = if(expanded) "收起" else "展开",
						style = MaterialTheme.typography.labelMedium,
					)
					Spacer(Modifier.width(2.dp))
					Icon(
						imageVector = if(expanded) Ph.CaretUp else Ph.CaretDown,
						contentDescription = null,
						modifier = Modifier.size(18.dp),
					)
				}
			}
			AnimatedVisibility(visible = expanded) {
				Column(Modifier.fillMaxWidth()) {
					HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.55f))
					MarkdownContent(
						markdown = note.body,
						modifier = Modifier.fillMaxWidth().padding(16.dp),
					)
				}
			}
		}
	}
}

internal fun renderMarkdownText(
	markdown: String,
	accentColor: Color,
	codeBgColor: Color,
): AnnotatedString = buildAnnotatedString {
	val lines = markdown.replace("\r\n", "\n").lines()
	var inCodeBlock = false
	lines.forEachIndexed { index, rawLine ->
		if(index > 0) append('\n')
		val trimmed = rawLine.trim()
		if(trimmed.startsWith("```")) {
			inCodeBlock = !inCodeBlock
			return@forEachIndexed
		}
		if(inCodeBlock) {
			withStyle(SpanStyle(fontFamily = FontFamily.Monospace, background = codeBgColor)) {
				append(rawLine)
			}
			return@forEachIndexed
		}
		if(trimmed == "---" || trimmed == "***" || trimmed == "___") {
			append("──────────")
			return@forEachIndexed
		}
		val headingMatch = Regex("^(#{1,4})\\s+(.+)$").matchEntire(trimmed)
		if(headingMatch != null) {
			val level = headingMatch.groupValues[1].length
			val size = when(level) {
				1 -> 15.sp
				2 -> 14.sp
				else -> 13.sp
			}
			val style = SpanStyle(
				fontWeight = FontWeight.SemiBold,
				fontSize = size,
				color = if(level <= 2) accentColor else Color.Unspecified,
			)
			withStyle(style) {
				appendInlineMarkdown(headingMatch.groupValues[2], accentColor, codeBgColor)
			}
			return@forEachIndexed
		}
		if(trimmed.startsWith("> ")) {
			withStyle(SpanStyle(fontStyle = FontStyle.Italic)) {
				append("▎ ")
				appendInlineMarkdown(trimmed.removePrefix("> "), accentColor, codeBgColor)
			}
			return@forEachIndexed
		}
		val bulletMatch = Regex("^(\\s*)[-*+]\\s+(.+)$").matchEntire(rawLine)
		if(bulletMatch != null) {
			val indent = "  ".repeat(bulletMatch.groupValues[1].length / 2)
			append("$indent• ")
			appendInlineMarkdown(bulletMatch.groupValues[2], accentColor, codeBgColor)
			return@forEachIndexed
		}
		appendInlineMarkdown(rawLine, accentColor, codeBgColor)
	}
}

private fun AnnotatedString.Builder.appendInlineMarkdown(
	text: String,
	accentColor: Color,
	codeBgColor: Color,
) {
	var i = 0
	while(i < text.length) {
		when {
			text.startsWith("**", i) -> {
				val end = text.indexOf("**", i + 2)
				if(end > i + 2) {
					withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) {
						appendInlineMarkdown(text.substring(i + 2, end), accentColor, codeBgColor)
					}
					i = end + 2
				} else {
					append("**"); i += 2
				}
			}
			text[i] == '`' -> {
				val end = text.indexOf('`', i + 1)
				if(end > i + 1) {
					withStyle(SpanStyle(fontFamily = FontFamily.Monospace, background = codeBgColor)) {
						append(text.substring(i + 1, end))
					}
					i = end + 1
				} else {
					append('`'); i++
				}
			}
			text[i] == '[' -> {
				val closeBracket = text.indexOf(']', i + 1)
				val openParen = if(closeBracket > i + 1 && closeBracket + 1 < text.length && text[closeBracket + 1] == '(') closeBracket + 1 else -1
				val closeParen = if(openParen != -1) text.indexOf(')', openParen + 1) else -1
				if(closeParen != -1) {
					withStyle(SpanStyle(color = accentColor, textDecoration = TextDecoration.Underline)) {
						append(text.substring(i + 1, closeBracket))
					}
					i = closeParen + 1
				} else {
					append('['); i++
				}
			}
			text[i] == '*' && (i + 1 >= text.length || text[i + 1] != ' ') -> {
				val end = text.indexOf('*', i + 1)
				if(end > i + 1) {
					withStyle(SpanStyle(fontStyle = FontStyle.Italic)) {
						append(text.substring(i + 1, end))
					}
					i = end + 1
				} else {
					append('*'); i++
				}
			}
			else -> {
				append(text[i]); i++
			}
		}
	}
}
