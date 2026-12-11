@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package org.ddnet.client

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

@Composable
internal fun AdminPlayerRow(player: SpectatorNative.RconPlayer, onClick: () -> Unit) {
	val profile by produceState<FriendProfile?>(null, player.name) { value = DdStatsClient.fetch(player.name) }
	Surface(
		onClick = onClick,
		modifier = Modifier.fillMaxWidth(),
		shape = MaterialTheme.shapes.medium,
		color = MaterialTheme.colorScheme.surfaceContainerLowest,
	) {
		Row(
			Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
			verticalAlignment = Alignment.CenterVertically,
			horizontalArrangement = Arrangement.spacedBy(12.dp),
		) {
			TeeAvatar(profile?.skinName.orEmpty(), profile?.colorBody, profile?.colorFeet, 38.dp, offlineProfile = true)
			Surface(
				shape = CircleShape,
				color = MaterialTheme.colorScheme.primaryContainer,
				contentColor = MaterialTheme.colorScheme.onPrimaryContainer,
			) {
				Text(
					player.id.toString(),
					modifier = Modifier.widthIn(min = 34.dp).padding(horizontal = 8.dp, vertical = 6.dp),
					style = MaterialTheme.typography.labelLarge,
					textAlign = TextAlign.Center,
				)
			}
			Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
				Text(
					player.name.ifBlank { "(未命名玩家)" },
					style = MaterialTheme.typography.titleSmall,
					maxLines = 1,
					overflow = TextOverflow.Ellipsis,
				)
				Text(
					listOfNotNull(
						player.team?.let { if(it == -1) "旁观" else "队伍 $it" },
						player.address.ifBlank { "未知地址" },
						player.client,
					).joinToString(" · "),
					style = MaterialTheme.typography.bodySmall,
					color = MaterialTheme.colorScheme.onSurfaceVariant,
					maxLines = 1,
					overflow = TextOverflow.Ellipsis,
				)
			}
			Text("处置", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary)
		}
	}
}

@Composable
internal fun AdminPlayerSheet(
	player: SpectatorNative.RconPlayer,
	busy: Boolean,
	error: String,
	onKick: (String) -> Unit,
	onBan: (String, String) -> Unit,
	onMute: (String, String) -> Unit,
	onSetTeam: () -> Unit,
	onUnmute: () -> Unit,
) {
	var reason by rememberSaveable(player.id) { mutableStateOf("违反服务器规则") }
	var minutes by rememberSaveable(player.id) { mutableStateOf("60") }
	var seconds by rememberSaveable(player.id) { mutableStateOf("300") }

	Column(
		Modifier
			.fillMaxWidth()
			.imePadding()
			.verticalScroll(rememberScrollState())
			.padding(horizontal = 20.dp)
			.padding(bottom = 28.dp),
		verticalArrangement = Arrangement.spacedBy(10.dp),
	) {
		Text("处置玩家", style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.SemiBold)
		Text(
			"#${player.id} · ${player.name.ifBlank { "(未命名玩家)" }} · ${player.address.ifBlank { "未知地址" }}",
			style = MaterialTheme.typography.bodyMedium,
			color = MaterialTheme.colorScheme.onSurfaceVariant,
		)
		OutlinedTextField(
			value = reason,
			onValueChange = { reason = it },
			modifier = Modifier.fillMaxWidth(),
			label = { Text("原因（踢出 / 封禁 / 禁言）") },
			singleLine = true,
			enabled = !busy,
			supportingText = { Text("会作为标准 RCON 命令的 reason 参数发送") },
		)
		Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
			OutlinedTextField(
				value = minutes,
				onValueChange = { value -> if(value.all { it.isDigit() }) minutes = value },
				modifier = Modifier.weight(1f),
				label = { Text("封禁分钟") },
				singleLine = true,
				enabled = !busy,
				keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
				supportingText = { Text("0 = 永久") },
			)
			OutlinedTextField(
				value = seconds,
				onValueChange = { value -> if(value.all { it.isDigit() }) seconds = value },
				modifier = Modifier.weight(1f),
				label = { Text("禁言秒数") },
				singleLine = true,
				enabled = !busy,
				keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
			)
		}
		if(error.isNotBlank()) {
			Text(error, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
		}
		Button(
			onClick = { onKick(reason) },
			enabled = !busy,
			modifier = Modifier.fillMaxWidth(),
		) {
			Text("踢出玩家")
		}
		Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
			Button(
				onClick = { onBan(minutes, reason) },
				enabled = !busy,
				modifier = Modifier.weight(1f),
			) {
				Text("封禁")
			}
			Button(
				onClick = { onMute(seconds, reason) },
				enabled = !busy,
				modifier = Modifier.weight(1f),
			) {
				Text("禁言")
			}
		}
		Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
			OutlinedButton(
				onClick = onSetTeam,
				enabled = !busy,
				modifier = Modifier.weight(1f),
			) {
				Text("移入观战")
			}
			OutlinedButton(
				onClick = onUnmute,
				enabled = !busy,
				modifier = Modifier.weight(1f),
			) {
				Text("解除禁言")
			}
		}
		if(busy) {
			LinearProgressIndicator(Modifier.fillMaxWidth())
		}
		Text(
			"命令会以当前管理员身份发送；服务器返回结果会追加到日志区。",
			style = MaterialTheme.typography.bodySmall,
			color = MaterialTheme.colorScheme.onSurfaceVariant,
		)
	}
}
