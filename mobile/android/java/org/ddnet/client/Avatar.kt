package org.ddnet.client

import android.content.ClipData
import android.content.ClipboardManager
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Star
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.SmallFloatingActionButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import java.util.Locale
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
internal fun TeeAvatar(
	skinName: String,
	colorBody: Int? = null,
	colorFeet: Int? = null,
	avatarSize: Dp = 46.dp,
	offlineProfile: Boolean = false,
) {
	val context = LocalContext.current
	val customColors = colorBody != null || colorFeet != null
	val placeholder = remember(context) { SkinRepository.placeholder(context) }
	val atlas by produceState(initialValue = placeholder, key1 = skinName, key2 = customColors, key3 = offlineProfile) {
		value = placeholder
		if(skinName.isNotBlank() && skinName != "default") {
			value = SkinRepository.load(context, skinName, customColors, offlineProfile) ?: placeholder
		}
	}
	val bodyTint = remember(colorBody, customColors) {
		if(customColors) skinColor(colorBody) ?: Color.White else null
	}
	val feetTint = remember(colorFeet, customColors) {
		if(customColors) skinColor(colorFeet) ?: Color.White else null
	}
	Box(
		modifier = Modifier.size(avatarSize),
		contentAlignment = Alignment.Center,
	) {
		val current = atlas
		if(current != null) {
			val bodyImage = if(customColors) current.grayscale ?: current.image else current.image
			val feetImage = if(customColors) current.grayscale ?: current.image else current.image
			Canvas(modifier = Modifier.fillMaxSize()) {
				val scale = size.width / TEE_CANVAS
				val originX = 32f
				val originY = 37.865f

				fun part(
					cx: Float,
					cy: Float,
					w: Float,
					h: Float,
					image: ImageBitmap,
					srcX: Int,
					srcY: Int,
					srcW: Int,
					srcH: Int,
					tint: Color?,
					flipX: Boolean = false,
				) {
					val left = ((originX + cx - w / 2f) * scale).roundToInt()
					val top = ((originY + cy - h / 2f) * scale).roundToInt()
					val width = (w * scale).roundToInt().coerceAtLeast(1)
					val height = (h * scale).roundToInt().coerceAtLeast(1)
					val filter = tint?.let { ColorFilter.tint(it, BlendMode.Modulate) }
					if(flipX) {
						withTransform({ scale(-1f, 1f, pivot = Offset.Zero) }) {
							drawImage(
								image = image,
								srcOffset = IntOffset(srcX, srcY),
								srcSize = IntSize(srcW, srcH),
								dstOffset = IntOffset(-(left + width), top),
								dstSize = IntSize(width, height),
								filterQuality = FilterQuality.Medium,
								colorFilter = filter,
							)
						}
					} else {
						drawImage(
							image = image,
							srcOffset = IntOffset(srcX, srcY),
							srcSize = IntSize(srcW, srcH),
							dstOffset = IntOffset(left, top),
							dstSize = IntSize(width, height),
							filterQuality = FilterQuality.Medium,
							colorFilter = filter,
						)
					}
				}

				part(-7f, 10f, 64f, 32f, feetImage, 192, 64, 64, 32, feetTint)
				part(0f, -4f, 64f, 64f, bodyImage, 96, 0, 96, 96, bodyTint)
				part(7f, 10f, 64f, 32f, feetImage, 192, 64, 64, 32, feetTint)

				part(-7f, 10f, 64f, 32f, feetImage, 192, 32, 64, 32, feetTint)
				part(0f, -4f, 64f, 64f, bodyImage, 0, 0, 96, 96, bodyTint)
				part(3.84f, -7.2f, 25.6f, 25.6f, bodyImage, 64, 96, 32, 32, bodyTint)
				part(12.16f, -7.2f, 25.6f, 25.6f, bodyImage, 64, 96, 32, 32, bodyTint, flipX = true)
				part(7f, 10f, 64f, 32f, feetImage, 192, 32, 64, 32, feetTint)
			}
		}
	}
}

private const val TEE_CANVAS = 64f

private fun skinColor(value: Int?): Color? {
	if(value == null) return null
	val hue = ((value shr 16) and 0xFF) / 255f
	val saturation = ((value shr 8) and 0xFF) / 255f
	val lightness = (value and 0xFF) / 255f
	return Color.hsl(
		hue = hue * 360f,
		saturation = saturation,
		lightness = 0.5f + lightness * 0.5f,
	)
}
