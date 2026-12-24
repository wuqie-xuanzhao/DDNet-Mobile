package org.ddnet.client

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.text.format.Formatter
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.staggeredgrid.LazyVerticalStaggeredGrid
import androidx.compose.foundation.lazy.staggeredgrid.StaggeredGridCells
import androidx.compose.foundation.lazy.staggeredgrid.StaggeredGridItemSpan
import androidx.compose.foundation.lazy.staggeredgrid.items
import androidx.compose.foundation.lazy.staggeredgrid.LazyStaggeredGridState
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.RandomAccessFile
import java.nio.channels.OverlappingFileLockException
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import android.net.Uri
import android.provider.OpenableColumns
import java.io.ByteArrayOutputStream
import kotlinx.coroutines.ensureActive

private const val RELOAD_SOUNDS = 15

private sealed interface LightboxTarget {
	val title: String
	val subtitle: String
	val slot: TextureSlot

	data class Workshop(
		override val slot: TextureSlot,
		val texture: WorkshopTexture,
		val downloaded: LocalResourceEntry?,
	) : LightboxTarget {
		override val title: String get() = texture.name
		override val subtitle: String get() = texture.author.ifBlank { "在线工坊" }
	}

	data class Local(
		override val slot: TextureSlot,
		val entry: LocalResourceEntry,
	) : LightboxTarget {
		override val title: String get() = entry.name
		override val subtitle: String get() = entry.author.ifBlank { entry.source.label }
	}

	data class DefaultAsset(
		override val slot: TextureSlot,
	) : LightboxTarget {
		override val title: String get() = "默认${slot.label}"
		override val subtitle: String get() = "DDNet 内置默认资源"
	}
}

private enum class WorkshopSort(val label: String) {
	DEFAULT("默认"),
	NAME_ASC("名称 A-Z"),
	NAME_DESC("名称 Z-A"),
	AUTHOR("作者"),
	DOWNLOADS("下载量"),
}

private enum class PreviewBackdrop(val label: String) {
	CHECKER("棋盘格"),
	DARK("纯黑"),
	LIGHT("浅色"),
}

@Composable
internal fun ResourceScreen(
	onBack: () -> Unit,
	liveSession: Boolean = false,
	active: Boolean = true,
	onPredictiveBack: (() -> Unit)? = null,
	background: (@Composable () -> Unit)? = null,
) {
	val context = LocalContext.current
	val scope = rememberCoroutineScope()
	var slot by rememberSaveable { mutableStateOf(TextureSlot.Game) }
	var query by rememberSaveable { mutableStateOf("") }
	var workshopSort by rememberSaveable { mutableStateOf(WorkshopSort.DEFAULT) }
	var sortMenuOpen by remember { mutableStateOf(false) }
	var catalog by remember { mutableStateOf<List<WorkshopTexture>?>(null) }
	var catalogLoading by remember { mutableStateOf(false) }
	var catalogError by remember { mutableStateOf("") }
	var busy by remember { mutableStateOf(false) }
	var busyIds by remember { mutableStateOf<Set<String>>(emptySet()) }
	var deleteConfirm by remember { mutableStateOf<LocalResourceEntry?>(null) }
	var lightbox by remember { mutableStateOf<LightboxTarget?>(null) }
	var error by remember { mutableStateOf("") }
	var notice by remember { mutableStateOf("") }
	var refresh by remember { mutableIntStateOf(0) }
	var queryReady by remember { mutableStateOf(false) }
	val gridState = rememberSaveable(saver = LazyStaggeredGridState.Saver) { LazyStaggeredGridState() }
	val userRoot = remember(context) { context.getExternalFilesDir(null)?.resolve("user") }

	val localEntries by produceState<List<LocalResourceEntry>>(emptyList(), userRoot, slot, refresh) {
		val root = userRoot
		value = if(root == null) {
			emptyList()
		} else {
			withContext(Dispatchers.IO) {
				parseWorkshopLibrary(SpectatorNative.resourceLibrary(), root, slot)
			}
		}
	}
	val activeEntry = remember(localEntries) { localEntries.firstOrNull { it.active } }

	fun reloadWorkshop() {
		if(catalogLoading) return
		scope.launch {
			catalogLoading = true
			catalogError = ""
			try {
				withContext(Dispatchers.IO) { SpectatorNative.resourceRefresh() }
				val deadline = System.currentTimeMillis() + 60_000
				while(true) {
					val parsed = withContext(Dispatchers.IO) {
						parseCatalogSnapshot(SpectatorNative.resourceCatalogQuery(slot.folder, query, workshopSort.ordinal))
					}
					if(parsed != null) {
						catalog = parsed.entries
						catalogError = parsed.error
						if(!parsed.loading) break
					}
					if(System.currentTimeMillis() > deadline) {
						catalogError = catalogError.ifEmpty { "加载工坊失败" }
						break
					}
					delay(500)
				}
			} catch(exception: CancellationException) {
				throw exception
			} catch(exception: Exception) {
				catalogError = exception.message ?: "加载工坊失败"
			} finally {
				catalogLoading = false
			}
		}
	}

	LaunchedEffect(Unit) {
		reloadWorkshop()
	}
	LaunchedEffect(slot, query, workshopSort) {
		if(!queryReady) {
			queryReady = true
			return@LaunchedEffect
		}
		delay(300)
		val parsed = withContext(Dispatchers.IO) {
			parseCatalogSnapshot(SpectatorNative.resourceCatalogQuery(slot.folder, query, workshopSort.ordinal))
		}
		if(parsed != null) {
			catalog = parsed.entries
			catalogError = parsed.error
		}
	}

	fun performApply(targetSlot: TextureSlot, operation: suspend (userRoot: File) -> Unit) {
		if(busy) return
		scope.launch {
			busy = true
			error = ""
			notice = ""
			try {
				val root = userRoot ?: error("存储不可用")
				val selection = targetSlot.activeFile(root)

				applyResource(
					context = context,
					selection = selection,
					action = targetSlot.reloadAction,
					liveSession = liveSession,
					onRollback = { SpectatorNative.resourceClearPointer(targetSlot.ordinal) },
				) {
					operation(root)
				}

			} catch(exception: CancellationException) {
				throw exception
			} catch(exception: Exception) {
				notice = ""
				error = exception.message ?: "操作失败"
			} finally {
				refresh++
				busy = false
			}
		}
	}

	fun downloadToLibrary(targetSlot: TextureSlot, texture: WorkshopTexture) {
		if(busy || texture.key in busyIds) return
		scope.launch {
			busyIds = busyIds + texture.key
			error = ""
			notice = ""
			try {
				val status = withContext(Dispatchers.IO) {
					SpectatorNative.resourceDownload(texture.hash)
				}
				check(status == 0) { if(status == 4) "已有资源正在下载或刷新" else "下载失败（$status）" }
				val deadline = System.currentTimeMillis() + 90_000
				var downloaded = false
				while(System.currentTimeMillis() < deadline) {
					val parsed = withContext(Dispatchers.IO) {
						parseCatalogSnapshot(SpectatorNative.resourceCatalogQuery(slot.folder, "", 0))
					}
					if(parsed != null) {
						if(parsed.entries.any { it.hash.equals(texture.hash, ignoreCase = true) && it.downloaded }) {
							downloaded = true
							break
						}
						if(!parsed.loading && parsed.error.isNotEmpty()) {
							error = parsed.error
							break
						}
					}
					delay(500)
				}
				check(downloaded) { "下载失败" }
				val refreshed = withContext(Dispatchers.IO) {
					parseCatalogSnapshot(SpectatorNative.resourceCatalogQuery(slot.folder, query, workshopSort.ordinal))
				}
				if(refreshed != null) catalog = refreshed.entries
				refresh++
			} catch(exception: CancellationException) {
				throw exception
			} catch(exception: Exception) {
				error = exception.message ?: "下载失败"
			} finally {
				busyIds = busyIds - texture.key
			}
		}
	}

	fun applyEntry(targetSlot: TextureSlot, entry: LocalResourceEntry) {
		performApply(targetSlot) {
			withContext(Dispatchers.IO) {
				val status = SpectatorNative.resourceApply(targetSlot.ordinal, entry.id)
				check(status == 0) { "应用失败（$status）" }
			}
		}
	}

	fun resetToDefault(targetSlot: TextureSlot) {
		performApply(targetSlot) {
			withContext(Dispatchers.IO) {
				val status = SpectatorNative.resourceClearActive(targetSlot.ordinal)
				check(status == 0) { "无法恢复默认（$status）" }
			}
		}
	}

	fun removeEntry(targetSlot: TextureSlot, entry: LocalResourceEntry) {
		if(entry.active) {
			performApply(targetSlot) {
				withContext(Dispatchers.IO) {
					val status = SpectatorNative.resourceDelete(targetSlot.ordinal, entry.id)
					check(status == 0) { "删除失败（$status）" }
				}
			}
		} else {
			scope.launch {
				error = ""
				notice = ""
				try {
					withContext(Dispatchers.IO) {
						val status = SpectatorNative.resourceDelete(targetSlot.ordinal, entry.id)
						check(status == 0) { "删除失败（$status）" }
					}
				} catch(exception: Exception) {
					error = exception.message ?: "删除失败"
				} finally {
					refresh++
				}
			}
		}
	}

	val importDocument = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
		val destination = slot
		if(uri != null) {
			performApply(destination) { root ->
				withContext(Dispatchers.IO) {
					val limit = if(destination.isMap) MAP_RESOURCE_LIMIT else TEXTURE_LIMIT
					val bytes = context.contentResolver.openInputStream(uri)?.use { readBoundedAsset(it, limit) }
						?: error("无法打开所选文件")
					val staged = File(context.cacheDir, "workshop-import-${destination.folder}.${destination.fileExtension}")
					writeBytesAtomic(staged, bytes)
					val name = resolveDisplayName(context, uri, "本地${destination.label}")
					val importStatus = SpectatorNative.resourceImport(destination.ordinal, staged, name)
					check(importStatus == 0) { "导入失败（$importStatus）" }
					val imported = parseWorkshopLibrary(SpectatorNative.resourceLibrary(), root, destination)
						.filter { it.source == ResourceSource.LOCAL }
						.maxByOrNull { it.updatedAt }
						?: error("导入失败")
					val applyStatus = SpectatorNative.resourceApply(destination.ordinal, imported.id)
					check(applyStatus == 0) { "应用导入资源失败（$applyStatus）" }
				}
			}
		}
	}

	fun launchImport() {
		if(slot.isMap) {
			importDocument.launch(arrayOf("*/*"))
		} else {
			importDocument.launch(arrayOf("image/png", "application/octet-stream"))
		}
	}

	fun leave() {
		if(!busy && lightbox == null) onBack()
	}

	SwipeBackContainer(
		enabled = active && !busy && lightbox == null,
		onBack = ::leave,
		onPredictiveBack = onPredictiveBack?.let { back -> { if(!busy && lightbox == null) back() } },
		background = background,
	) {
		Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface)) {
			BackTitleHeader("资源与工坊", onBack = ::leave)
			LazyRow(
				contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
				horizontalArrangement = Arrangement.spacedBy(8.dp),
			) {
				items(TextureSlot.entries) { option ->
					FilterChip(
						selected = slot == option,
						onClick = {
							slot = option
							scope.launch { gridState.scrollToItem(0) }
						},
						label = { Text(option.label) },
						enabled = !busy,
					)
				}
			}

			val visibleWorkshop = catalog.orEmpty()
			val workshopByHash = remember(localEntries) {
				localEntries.mapNotNull { entry -> entry.workshopHash?.lowercase()?.let { it to entry } }.toMap()
			}

			if(busy) LinearProgressIndicator(Modifier.fillMaxWidth())
			if(error.isNotEmpty() || notice.isNotEmpty()) {
				StatusNoticeBanner(
					message = error.ifEmpty { notice },
					isError = error.isNotEmpty(),
					onDismiss = {
						error = ""
						notice = ""
					},
					modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
				)
			}

			BoxWithConstraints(Modifier.weight(1f)) {
				val columns = if(maxWidth >= 700.dp) 3 else 2
				if(catalog == null && catalogLoading) {
					LoadingState("正在加载工坊目录…")
				} else {
				LazyVerticalStaggeredGrid(
					columns = StaggeredGridCells.Fixed(columns),
					state = gridState,
					modifier = Modifier.fillMaxSize(),
					contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 24.dp),
					horizontalArrangement = Arrangement.spacedBy(10.dp),
					verticalItemSpacing = 10.dp,
				) {
					item(key = "local_header", span = StaggeredGridItemSpan.FullLine) {
						LobbySectionHeader("本地资源库", count = localEntries.size + 1)
					}

					item(key = "local_list", span = StaggeredGridItemSpan.FullLine) {
						LocalLibraryCard(
							slot = slot,
							entries = localEntries,
							revision = refresh,
							busy = busy,
							activeIsDefault = activeEntry == null,
							onPreviewDefault = { lightbox = LightboxTarget.DefaultAsset(slot) },
							onApplyDefault = { resetToDefault(slot) },
							onImport = ::launchImport,
							onPreview = { entry -> lightbox = LightboxTarget.Local(slot, entry) },
							onApply = { entry -> applyEntry(slot, entry) },
							onDelete = { entry -> deleteConfirm = entry },
						)
					}

					item(key = "workshop_header", span = StaggeredGridItemSpan.FullLine) {
						Row(
							modifier = Modifier.fillMaxWidth().padding(top = 4.dp),
							verticalAlignment = Alignment.CenterVertically,
							horizontalArrangement = Arrangement.SpaceBetween,
						) {
							Row(
								verticalAlignment = Alignment.CenterVertically,
								horizontalArrangement = Arrangement.spacedBy(8.dp),
							) {
								Text(
									text = "在线工坊",
									style = MaterialTheme.typography.titleSmall,
									color = MaterialTheme.colorScheme.primary,
								)
								if(catalog != null) {
									Surface(
										shape = CircleShape,
										color = MaterialTheme.colorScheme.secondaryContainer,
										contentColor = MaterialTheme.colorScheme.onSecondaryContainer,
									) {
										Text(
											text = "${visibleWorkshop.size}",
											modifier = Modifier.padding(horizontal = 8.dp, vertical = 2.dp),
											style = MaterialTheme.typography.labelSmall,
										)
									}
								}
							}
							TextButton(
								onClick = { reloadWorkshop() },
								enabled = !catalogLoading,
								contentPadding = PaddingValues(horizontal = 10.dp, vertical = 0.dp),
							) {
								if(catalogLoading) CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp) else Icon(Icons.Filled.Refresh, contentDescription = null, modifier = Modifier.size(16.dp))
								Spacer(Modifier.width(4.dp))
								Text(if(catalog == null) "加载目录" else "刷新")
							}
							Box {
								TextButton(onClick = { sortMenuOpen = true }, contentPadding = PaddingValues(horizontal = 8.dp, vertical = 0.dp)) {
									Text(workshopSort.label)
									Icon(Icons.Filled.ArrowDropDown, contentDescription = null, modifier = Modifier.size(18.dp))
								}
								DropdownMenu(expanded = sortMenuOpen, onDismissRequest = { sortMenuOpen = false }) {
									for(option in WorkshopSort.entries) {
										DropdownMenuItem(
											text = { Text(option.label) },
											trailingIcon = if(option == workshopSort) ({
												Icon(Icons.Filled.Check, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
											}) else null,
											onClick = {
												workshopSort = option
												sortMenuOpen = false
												scope.launch { gridState.scrollToItem(0) }
											},
										)
									}
								}
							}
						}
					}

					if(catalogError.isNotEmpty()) {
						item(key = "workshop_error", span = StaggeredGridItemSpan.FullLine) {
							StatusNoticeBanner(
								message = catalogError,
								isError = true,
								actionLabel = "重试",
								onAction = { reloadWorkshop() },
							)
						}
					}

					if(catalog != null) {
						item(key = "search", span = StaggeredGridItemSpan.FullLine) {
							LobbySearchField(
								query = query,
								onQueryChange = { query = it },
								placeholder = "搜索${slot.label}名称或作者",
								modifier = Modifier.padding(horizontal = 0.dp),
							)
						}
						if(visibleWorkshop.isEmpty()) {
							item(key = "workshop_empty", span = StaggeredGridItemSpan.FullLine) {
								EmptyState("没有匹配的工坊资源", "切换分类或清空搜索词试试")
							}
						} else {
							items(visibleWorkshop, key = { it.key }) { texture ->
								val localMatch = workshopByHash[texture.hash.lowercase()]
								WorkshopGridCard(
									texture = texture,
									localEntry = localMatch,
									busy = busy,
									downloading = texture.key in busyIds,
									onPreviewClick = {
										lightbox = LightboxTarget.Workshop(slot, texture, localMatch)
									},
									onDownloadClick = { downloadToLibrary(slot, texture) },
									onApplyClick = { localMatch?.let { applyEntry(slot, it) } },
								)
							}
						}
					}
				}
				if(catalogLoading) {
					Box(Modifier.fillMaxSize().padding(top = 12.dp), contentAlignment = Alignment.TopCenter) {
						CircularProgressIndicator()
					}
				}
				BackToTopButton(
					visible = { gridState.firstVisibleItemIndex > 0 },
					onClick = { scope.launch { gridState.animateScrollToItem(0) } },
					modifier = Modifier.align(Alignment.BottomEnd).padding(16.dp),
				)
				}
			}
		}
	}

	deleteConfirm?.let { entry ->
		AlertDialog(
			onDismissRequest = { deleteConfirm = null },
			title = { Text("删除「${entry.name}」？") },
			text = {
				Text(
					if(entry.active) "该资源当前正在使用，删除后将同时恢复为默认${slot.label}。"
					else "仅删除本地资源库中的缓存文件，之后可随时在工坊重新下载。",
				)
			},
			confirmButton = {
				Button(
					onClick = {
						val target = entry
						deleteConfirm = null
						removeEntry(slot, target)
					},
					colors = ButtonDefaults.buttonColors(
						containerColor = MaterialTheme.colorScheme.error,
						contentColor = MaterialTheme.colorScheme.onError,
					),
				) { Text("确认删除") }
			},
			dismissButton = { TextButton(onClick = { deleteConfirm = null }) { Text("取消") } },
		)
	}

	lightbox?.let { target ->
		val currentLocal = when(target) {
			is LightboxTarget.Workshop -> localEntries.firstOrNull {
				it.workshopHash.equals(target.texture.hash, ignoreCase = true)
			}
			is LightboxTarget.Local -> localEntries.firstOrNull { it.id == target.entry.id } ?: target.entry
			is LightboxTarget.DefaultAsset -> null
		}
		ResourceLightboxDialog(
			target = target,
			localEntry = currentLocal,
			busy = busy,
			downloading = target is LightboxTarget.Workshop && target.texture.key in busyIds,
			onDismiss = { lightbox = null },
			onDownload = if(target is LightboxTarget.Workshop && currentLocal == null) {
				{ downloadToLibrary(target.slot, target.texture) }
			} else null,
			onApply = if(currentLocal != null && !currentLocal.active) {
				{
					lightbox = null
					applyEntry(target.slot, currentLocal)
				}
			} else null,
		)
	}
}

@Composable
private fun LocalLibraryCard(
	slot: TextureSlot,
	entries: List<LocalResourceEntry>,
	revision: Int,
	busy: Boolean,
	activeIsDefault: Boolean,
	onPreviewDefault: () -> Unit,
	onApplyDefault: () -> Unit,
	onImport: () -> Unit,
	onPreview: (LocalResourceEntry) -> Unit,
	onApply: (LocalResourceEntry) -> Unit,
	onDelete: (LocalResourceEntry) -> Unit,
) {
	val context = LocalContext.current
	Surface(
		shape = MaterialTheme.shapes.large,
		color = MaterialTheme.colorScheme.surfaceContainerLow,
		modifier = Modifier.fillMaxWidth(),
	) {
		Column(modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp)) {
			Row(
				modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
				verticalAlignment = Alignment.CenterVertically,
				horizontalArrangement = Arrangement.spacedBy(10.dp),
			) {
				LeftThumbnailBox(
					slot = slot,
					localFile = null,
					webpPreviewFile = null,
					revision = revision,
					sizeDp = 52,
					onClick = onPreviewDefault,
				)
				Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
					Text(
						text = if(slot.isMap) "默认实体层背景图" else "默认贴图",
						style = MaterialTheme.typography.bodyMedium,
						maxLines = 1,
						overflow = TextOverflow.Ellipsis,
					)
					Text(
						text = "DDNet 内置默认资源",
						style = MaterialTheme.typography.bodySmall,
						color = MaterialTheme.colorScheme.onSurfaceVariant,
						maxLines = 1,
						overflow = TextOverflow.Ellipsis,
					)
				}
				if(activeIsDefault) {
					Surface(
						shape = CircleShape,
						color = MaterialTheme.colorScheme.primaryContainer,
						contentColor = MaterialTheme.colorScheme.onPrimaryContainer,
					) {
						Row(
							modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp),
							verticalAlignment = Alignment.CenterVertically,
							horizontalArrangement = Arrangement.spacedBy(4.dp),
						) {
							Icon(Icons.Filled.Check, contentDescription = null, modifier = Modifier.size(14.dp))
							Text("使用中", style = MaterialTheme.typography.labelSmall)
						}
					}
				} else {
					FilledTonalButton(
						onClick = onApplyDefault,
						enabled = !busy,
						contentPadding = PaddingValues(horizontal = 12.dp, vertical = 0.dp),
					) { Text("应用") }
				}
			}
			entries.forEachIndexed { index, entry ->
				if(index > 0) {
					HorizontalDivider(
						modifier = Modifier.padding(vertical = 6.dp),
						color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.45f),
					)
				}
				Row(
					modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
					verticalAlignment = Alignment.CenterVertically,
					horizontalArrangement = Arrangement.spacedBy(10.dp),
				) {
					LeftThumbnailBox(
						slot = slot,
						localFile = entry.file,
						webpPreviewFile = entry.previewFile,
						revision = revision,
						sizeDp = 52,
						onClick = { onPreview(entry) },
					)
					Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
						Text(
							text = entry.name,
							style = MaterialTheme.typography.bodyMedium,
							maxLines = 1,
							overflow = TextOverflow.Ellipsis,
						)
						val sizeLabel = remember(entry.fileSize) { Formatter.formatShortFileSize(context, entry.fileSize) }
						val meta = buildString {
							append(entry.source.label)
							if(entry.author.isNotBlank()) append(" · ${entry.author}")
							append(" · $sizeLabel")
						}
						Text(
							text = meta,
							style = MaterialTheme.typography.bodySmall,
							color = MaterialTheme.colorScheme.onSurfaceVariant,
							maxLines = 1,
							overflow = TextOverflow.Ellipsis,
						)
					}
					if(entry.active) {
						Surface(
							shape = CircleShape,
							color = MaterialTheme.colorScheme.primaryContainer,
							contentColor = MaterialTheme.colorScheme.onPrimaryContainer,
						) {
							Row(
								modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp),
								verticalAlignment = Alignment.CenterVertically,
								horizontalArrangement = Arrangement.spacedBy(4.dp),
							) {
								Icon(Icons.Filled.Check, contentDescription = null, modifier = Modifier.size(14.dp))
								Text("使用中", style = MaterialTheme.typography.labelSmall)
							}
						}
					} else {
						FilledTonalButton(
							onClick = { onApply(entry) },
							enabled = !busy,
							contentPadding = PaddingValues(horizontal = 12.dp, vertical = 0.dp),
						) { Text("应用") }
					}
					IconButton(
						onClick = { onDelete(entry) },
						enabled = !busy,
						modifier = Modifier.size(36.dp),
					) {
						Icon(
							Icons.Filled.Delete,
							contentDescription = "删除",
							tint = MaterialTheme.colorScheme.onSurfaceVariant,
							modifier = Modifier.size(18.dp),
						)
					}
				}
			}
			if(entries.isNotEmpty()) {
				HorizontalDivider(
					modifier = Modifier.padding(vertical = 6.dp),
					color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.45f),
				)
			}
			OutlinedButton(
				onClick = onImport,
				enabled = !busy,
				modifier = Modifier.fillMaxWidth().padding(top = 4.dp),
			) {
				Icon(Icons.Filled.Add, contentDescription = null, modifier = Modifier.size(18.dp))
				Spacer(Modifier.width(4.dp))
				Text(if(slot.isMap) "导入 .map" else "导入 PNG")
			}
		}
	}
}

@Composable
private fun WorkshopMasonryImage(texture: WorkshopTexture, onClick: () -> Unit, modifier: Modifier = Modifier) {
	val context = LocalContext.current
	val bitmap by produceState<Bitmap?>(null, texture.hash, texture.preview) {
		value = null
		value = withContext(Dispatchers.IO) {
			val bytes = loadOrCacheWorkshopWebpBytes(context, texture.hash, texture.preview) ?: return@withContext null
			decodeSampledBitmap(bytes, maxEdge = 320)
		}
	}
	val currentBitmap = bitmap
	val aspect = 4f / 3f
	Box(
		modifier = modifier
			.aspectRatio(aspect)
			.clip(MaterialTheme.shapes.small)
			.background(Color(0xFF1F2329))
			.clickable(onClick = onClick),
	) {
		CheckerboardBackground(modifier = Modifier.fillMaxSize(), darkMode = true)
		if(currentBitmap != null) {
			Image(
				bitmap = currentBitmap.asImageBitmap(),
				contentDescription = "点击放大预览",
				contentScale = ContentScale.Crop,
				filterQuality = FilterQuality.None,
				modifier = Modifier.fillMaxSize(),
			)
		} else {
			Text(
				text = texture.fileExtension.uppercase(),
				style = MaterialTheme.typography.labelSmall,
				color = Color.White.copy(alpha = 0.72f),
				modifier = Modifier.align(Alignment.Center),
			)
		}
		Surface(
			shape = CircleShape,
			color = Color.Black.copy(alpha = 0.55f),
			contentColor = Color.White,
			modifier = Modifier.align(Alignment.BottomEnd).padding(3.dp).size(18.dp),
		) {
			Icon(
				imageVector = Icons.Filled.Search,
				contentDescription = "放大",
				modifier = Modifier.padding(3.dp),
			)
		}
	}
}

@Composable
private fun WorkshopGridCard(
	texture: WorkshopTexture,
	localEntry: LocalResourceEntry?,
	busy: Boolean,
	downloading: Boolean,
	onPreviewClick: () -> Unit,
	onDownloadClick: () -> Unit,
	onApplyClick: () -> Unit,
) {
	var focused by remember { mutableStateOf(false) }
	val focusScope = rememberCoroutineScope()
	val bringIntoViewRequester = remember { BringIntoViewRequester() }
	Surface(
		shape = MaterialTheme.shapes.large,
		color = MaterialTheme.colorScheme.surfaceContainerLow,
		modifier = Modifier
			.fillMaxWidth()
			.border(
				width = if(focused) 2.dp else 0.dp,
				color = if(focused) MaterialTheme.colorScheme.primary else Color.Transparent,
				shape = MaterialTheme.shapes.large,
			)
			.bringIntoViewRequester(bringIntoViewRequester)
			.onFocusChanged { state ->
				focused = state.isFocused
				if(state.isFocused) focusScope.launch { bringIntoViewRequester.bringIntoView() }
			}
			.onKeyEvent { event ->
				if(event.type == KeyEventType.KeyDown && (event.key == Key.DirectionCenter || event.key == Key.Enter)) {
					onPreviewClick()
					true
				} else {
					false
				}
			}
			.focusable(),
	) {
		Column(
			modifier = Modifier.fillMaxWidth().padding(10.dp),
			verticalArrangement = Arrangement.spacedBy(8.dp),
		) {
			WorkshopMasonryImage(
				texture = texture,
				onClick = onPreviewClick,
				modifier = Modifier.fillMaxWidth(),
			)
			Column(
				modifier = Modifier.fillMaxWidth(),
				verticalArrangement = Arrangement.spacedBy(2.dp),
			) {
				Text(
					text = texture.name,
					style = MaterialTheme.typography.titleSmall,
					maxLines = 2,
					overflow = TextOverflow.Ellipsis,
				)
				Text(
					text = texture.author.ifBlank { "未知作者" },
					style = MaterialTheme.typography.bodySmall,
					color = MaterialTheme.colorScheme.onSurfaceVariant,
					maxLines = 1,
					overflow = TextOverflow.Ellipsis,
				)
				if(texture.downloads > 0) {
					Text(
						text = "${texture.downloads} 次下载",
						style = MaterialTheme.typography.bodySmall,
						color = MaterialTheme.colorScheme.onSurfaceVariant,
						maxLines = 1,
					)
				}
				if(localEntry != null) {
					Surface(
						shape = CircleShape,
						color = if(localEntry.active) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.secondaryContainer,
						contentColor = if(localEntry.active) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSecondaryContainer,
					) {
						Text(
							text = if(localEntry.active) "使用中" else "已下载",
							modifier = Modifier.padding(horizontal = 6.dp, vertical = 1.dp),
							style = MaterialTheme.typography.labelSmall,
						)
					}
				}
			}
			when {
				downloading -> {
					OutlinedButton(
						onClick = {},
						enabled = false,
						modifier = Modifier.fillMaxWidth().height(34.dp),
						contentPadding = PaddingValues(horizontal = 8.dp, vertical = 0.dp),
					) { Text("下载中…", style = MaterialTheme.typography.labelMedium) }
				}
				localEntry?.active == true -> {
					OutlinedButton(
						onClick = {},
						enabled = false,
						modifier = Modifier.fillMaxWidth().height(34.dp),
						contentPadding = PaddingValues(horizontal = 8.dp, vertical = 0.dp),
					) { Text("使用中", style = MaterialTheme.typography.labelMedium) }
				}
				localEntry != null -> {
					Button(
						onClick = onApplyClick,
						enabled = !busy,
						modifier = Modifier.fillMaxWidth().height(34.dp),
						contentPadding = PaddingValues(horizontal = 8.dp, vertical = 0.dp),
					) { Text("应用", style = MaterialTheme.typography.labelMedium) }
				}
				else -> {
					FilledTonalButton(
						onClick = onDownloadClick,
						enabled = !busy,
						modifier = Modifier.fillMaxWidth().height(34.dp),
						contentPadding = PaddingValues(horizontal = 8.dp, vertical = 0.dp),
					) { Text("下载", style = MaterialTheme.typography.labelMedium) }
				}
			}
		}
	}
}

@Composable
private fun LeftThumbnailBox(
	slot: TextureSlot,
	localFile: File?,
	webpPreviewFile: File?,
	revision: Int,
	sizeDp: Int,
	onClick: () -> Unit,
) {
	val context = LocalContext.current
	val bitmap by produceState<Bitmap?>(null, slot, localFile, webpPreviewFile, revision) {
		value = null
		value = withContext(Dispatchers.IO) {
			decodePreviewBitmap(
				context = context,
				slot = slot,
				localFile = localFile,
				webpPreviewFile = webpPreviewFile,
				maxEdge = 220,
			)
		}
	}
	ThumbnailFrame(bitmap = bitmap, fallbackLabel = if(slot.isMap) "MAP" else "PNG", sizeDp = sizeDp, onClick = onClick)
}

@Composable
private fun WorkshopThumbnailBox(
	texture: WorkshopTexture,
	sizeDp: Int,
	onClick: () -> Unit,
) {
	val context = LocalContext.current
	val bitmap by produceState<Bitmap?>(null, texture.hash, texture.preview) {
		value = null
		value = withContext(Dispatchers.IO) {
			val bytes = loadOrCacheWorkshopWebpBytes(context, texture.hash, texture.preview) ?: return@withContext null
			decodeSampledBitmap(bytes, maxEdge = 220)
		}
	}
	ThumbnailFrame(bitmap = bitmap, fallbackLabel = texture.fileExtension.uppercase(), sizeDp = sizeDp, onClick = onClick)
}

@Composable
private fun ThumbnailFrame(
	bitmap: Bitmap?,
	fallbackLabel: String,
	sizeDp: Int,
	onClick: () -> Unit,
) {
	Surface(
		shape = MaterialTheme.shapes.small,
		color = Color(0xFF1F2329),
		modifier = Modifier
			.size(sizeDp.dp)
			.clip(MaterialTheme.shapes.small)
			.border(1.dp, MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f), MaterialTheme.shapes.small)
			.clickable(onClick = onClick),
	) {
		Box(Modifier.fillMaxSize()) {
			CheckerboardBackground(modifier = Modifier.fillMaxSize(), darkMode = true)
			val currentBitmap = bitmap
			if(currentBitmap != null) {
				Image(
					bitmap = currentBitmap.asImageBitmap(),
					contentDescription = "点击放大预览",
					contentScale = ContentScale.Fit,
					filterQuality = FilterQuality.None,
					modifier = Modifier.fillMaxSize().padding(3.dp),
				)
			} else {
				Text(
					text = fallbackLabel,
					style = MaterialTheme.typography.labelSmall,
					color = Color.White.copy(alpha = 0.72f),
					modifier = Modifier.align(Alignment.Center),
				)
			}
			Surface(
				shape = CircleShape,
				color = Color.Black.copy(alpha = 0.55f),
				contentColor = Color.White,
				modifier = Modifier.align(Alignment.BottomEnd).padding(3.dp).size(18.dp),
			) {
				Icon(
					imageVector = Icons.Filled.Search,
					contentDescription = "放大",
					modifier = Modifier.padding(3.dp),
				)
			}
		}
	}
}

@Composable
private fun ResourceLightboxDialog(
	target: LightboxTarget,
	localEntry: LocalResourceEntry?,
	busy: Boolean,
	downloading: Boolean,
	onDismiss: () -> Unit,
	onDownload: (() -> Unit)?,
	onApply: (() -> Unit)?,
) {
	val context = LocalContext.current
	val bitmap by produceState<Bitmap?>(null, target, localEntry) {
		value = null
		value = withContext(Dispatchers.IO) {
			when(target) {
				is LightboxTarget.Workshop -> {
					val bytes = localEntry?.previewFile?.takeIf { it.isFile }?.readBytes()
						?: loadOrCacheWorkshopWebpBytes(context, target.texture.hash, target.texture.preview)
					bytes?.let { decodeSampledBitmap(it, maxEdge = 2048) }
				}
				is LightboxTarget.Local -> decodePreviewBitmap(
					context = context,
					slot = target.slot,
					localFile = target.entry.file,
					webpPreviewFile = target.entry.previewFile,
					maxEdge = 2048,
				)
				is LightboxTarget.DefaultAsset -> decodePreviewBitmap(
					context = context,
					slot = target.slot,
					localFile = null,
					webpPreviewFile = null,
					maxEdge = 2048,
				)
			}
		}
	}
	var backdrop by remember { mutableStateOf(PreviewBackdrop.CHECKER) }
	var scale by remember { mutableFloatStateOf(1f) }
	var offset by remember { mutableStateOf(Offset.Zero) }

	Dialog(
		onDismissRequest = onDismiss,
		properties = DialogProperties(usePlatformDefaultWidth = false),
	) {
		Surface(
			modifier = Modifier.fillMaxSize(),
			color = Color(0xFF0E1014),
			contentColor = Color.White,
		) {
			Column(Modifier.fillMaxSize()) {
				Row(
					modifier = Modifier
						.fillMaxWidth()
						.padding(horizontal = 12.dp, vertical = 10.dp),
					verticalAlignment = Alignment.CenterVertically,
					horizontalArrangement = Arrangement.spacedBy(8.dp),
				) {
					IconButton(onClick = onDismiss) {
						Icon(Icons.Filled.Close, contentDescription = "关闭预览")
					}
					Column(modifier = Modifier.weight(1f)) {
						Text(target.title, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
						Text(
							text = "${target.subtitle} · 双指缩放或双击放大 (${String.format(java.util.Locale.US, "%.1fx", scale)})",
							style = MaterialTheme.typography.bodySmall,
							color = Color.White.copy(alpha = 0.72f),
							maxLines = 1,
							overflow = TextOverflow.Ellipsis,
						)
					}
					TextButton(
						onClick = {
							scale = 1f
							offset = Offset.Zero
						},
						enabled = scale != 1f || offset != Offset.Zero,
					) { Text("1:1") }
				}

				Box(
					modifier = Modifier
						.weight(1f)
						.fillMaxWidth()
						.clipToBounds()
						.pointerInput(Unit) {
							detectTransformGestures { _, pan, zoom, _ ->
								val nextScale = (scale * zoom).coerceIn(1f, 5f)
								scale = nextScale
								offset = if(nextScale > 1f) {
									val maxX = size.width * (nextScale - 1f) * 0.55f
									val maxY = size.height * (nextScale - 1f) * 0.55f
									Offset(
										x = (offset.x + pan.x).coerceIn(-maxX, maxX),
										y = (offset.y + pan.y).coerceIn(-maxY, maxY),
									)
								} else {
									Offset.Zero
								}
							}
						}
						.pointerInput(Unit) {
							detectTapGestures(
								onDoubleTap = {
									if(scale > 1.2f) {
										scale = 1f
										offset = Offset.Zero
									} else {
										scale = 2.5f
									}
								},
							)
						},
					contentAlignment = Alignment.Center,
				) {
					when(backdrop) {
						PreviewBackdrop.CHECKER -> CheckerboardBackground(Modifier.fillMaxSize(), darkMode = true)
						PreviewBackdrop.DARK -> Box(Modifier.fillMaxSize().background(Color(0xFF101216)))
						PreviewBackdrop.LIGHT -> Box(Modifier.fillMaxSize().background(Color(0xFFE7E9EE)))
					}
					val currentBitmap = bitmap
					if(currentBitmap != null) {
						Image(
							bitmap = currentBitmap.asImageBitmap(),
							contentDescription = target.title,
							contentScale = ContentScale.Fit,
							filterQuality = if(target.slot.isMap) FilterQuality.Medium else FilterQuality.None,
							modifier = Modifier
								.fillMaxSize()
								.padding(12.dp)
								.graphicsLayer {
									scaleX = scale
									scaleY = scale
									translationX = offset.x
									translationY = offset.y
								},
						)
					} else {
						Text(
							text = if(target.slot.isMap) "本地 .map 地图暂无 WebP 缩略图" else "正在加载高清 WebP 预览…",
							color = if(backdrop == PreviewBackdrop.LIGHT) Color.Black else Color.White.copy(alpha = 0.8f),
						)
					}
				}

				Row(
					modifier = Modifier
						.fillMaxWidth()
						.padding(horizontal = 16.dp, vertical = 12.dp),
					verticalAlignment = Alignment.CenterVertically,
					horizontalArrangement = Arrangement.spacedBy(8.dp),
				) {
					PreviewBackdrop.entries.forEach { mode ->
						FilterChip(
							selected = backdrop == mode,
							onClick = { backdrop = mode },
							label = { Text(mode.label) },
						)
					}
					Spacer(Modifier.weight(1f))
					when {
						downloading -> OutlinedButton(onClick = {}, enabled = false) { Text("下载中…") }
						onDownload != null -> FilledTonalButton(onClick = onDownload, enabled = !busy) { Text("下载") }
						onApply != null -> Button(onClick = onApply, enabled = !busy) { Text("应用") }
						localEntry?.active == true -> OutlinedButton(onClick = {}, enabled = false) { Text("使用中") }
					}
				}
			}
		}
	}
}

@Composable
private fun CheckerboardBackground(modifier: Modifier = Modifier, darkMode: Boolean) {
	val c1 = if(darkMode) Color(0xFF262A31) else Color(0xFFDCDFE4)
	val c2 = if(darkMode) Color(0xFF1B1E24) else Color(0xFFF3F4F6)
	Canvas(modifier = modifier) {
		drawRect(c2)
		val step = 10.dp.toPx().coerceAtLeast(8f)
		val cols = (size.width / step).toInt() + 1
		val rows = (size.height / step).toInt() + 1
		for(y in 0..rows) {
			for(x in 0..cols) {
				if((x + y) % 2 == 0) {
					drawRect(
						color = c1,
						topLeft = Offset(x * step, y * step),
						size = Size(step, step),
					)
				}
			}
		}
	}
}

// 音效包管理：语义上属于声音而非贴图工坊，设置页「声音」与游戏内设置共用。
@Composable
internal fun SoundPackSection(liveSession: Boolean = false) {
	val context = LocalContext.current
	val scope = rememberCoroutineScope()
	var busy by remember { mutableStateOf(false) }
	var error by remember { mutableStateOf("") }
	var notice by remember { mutableStateOf("") }
	var refresh by remember { mutableIntStateOf(0) }
	val root = context.getExternalFilesDir(null)?.resolve("user/assets")
	val selection = root?.resolve("mobile-audio/active")
	val customSound = remember(refresh) { SpectatorNative.soundPackActive() }
	fun performSound(operation: suspend () -> Unit) {
		if(busy) return
		scope.launch {
			busy = true
			error = ""
			notice = ""
			try {
				val target = selection ?: error("存储不可用")

				applyResource(context, target, RELOAD_SOUNDS, liveSession, operation = operation)

			} catch(exception: CancellationException) {
				throw exception
			} catch(exception: Exception) {
				notice = ""
				error = exception.message ?: "操作失败"
			} finally {
				refresh++
				busy = false
			}
		}
	}
	val importSounds = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
		if(uri != null) performSound {
			withContext(Dispatchers.IO) {
				val bytes = context.contentResolver.openInputStream(uri)?.use { readBoundedAsset(it, 64 * 1024 * 1024) }
					?: error("无法打开音效包")
				val staged = File(context.cacheDir, "sound-pack-import.zip")
				writeBytesAtomic(staged, bytes)
				val status = SpectatorNative.soundPackImport(staged)
				check(status == 0) { "导入失败（$status）" }
			}
		}
	}
	Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
		Row(
			modifier = Modifier.fillMaxWidth(),
			verticalAlignment = Alignment.CenterVertically,
			horizontalArrangement = Arrangement.SpaceBetween,
		) {
			Text("当前音效包", style = MaterialTheme.typography.bodyLarge)
			Surface(
				shape = CircleShape,
				color = if(customSound) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceContainerHigh,
				contentColor = if(customSound) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSurfaceVariant,
			) {
				Text(
					text = if(customSound) "自定义音效包" else "默认",
					modifier = Modifier.padding(horizontal = 10.dp, vertical = 2.dp),
					style = MaterialTheme.typography.labelMedium,
				)
			}
		}
		Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
			OutlinedButton(
				enabled = !busy,
				onClick = { importSounds.launch(arrayOf("application/zip", "application/octet-stream")) },
				modifier = Modifier.weight(1f),
			) { Text("导入音效 ZIP") }
			if(customSound) {
				TextButton(
					enabled = !busy,
					onClick = {
						performSound {
							withContext(Dispatchers.IO) {
								val status = SpectatorNative.soundPackClear()
								check(status == 0) { "无法恢复默认音效（$status）" }
							}
						}
					},
				) { Text("恢复默认") }
			}
		}
		if(busy) LinearProgressIndicator(Modifier.fillMaxWidth())
		if(error.isNotEmpty() || notice.isNotEmpty()) {
			StatusNoticeBanner(
				message = error.ifEmpty { notice },
				isError = error.isNotEmpty(),
				onDismiss = {
					error = ""
					notice = ""
				},
			)
		}
	}
}

private suspend fun applyResource(
	context: Context,
	selection: File,
	action: Int,
	liveSession: Boolean,
	onRollback: () -> Unit = {},
	operation: suspend () -> Unit,
) = withContext(Dispatchers.IO + NonCancellable) {
	// Both the lobby and the game can edit the same selection. Keep it locked until
	// the engine has consumed it or the previous selection has been restored.
	val limit = if(action == TextureSlot.EntityBg.reloadAction) MAP_RESOURCE_LIMIT else TEXTURE_LIMIT
	RandomAccessFile(context.filesDir.resolve("asset-selection.lock"), "rw").use { file ->
		val lock = try {
			file.channel.tryLock()
		} catch(_: OverlappingFileLockException) {
			null
		}
		checkNotNull(lock) { "上一项资源仍在应用" }.use {
			if(liveSession) check(ClientActivity.nativeResourceReloadResult(0) != 0) { "上一项资源仍在应用" }
			val previous = if(liveSession && selection.isFile) {
				selection.inputStream().use { readBoundedAsset(it, limit) }
			} else null
			operation()
			if(liveSession && !waitForResourceReload(action)) {
				if(previous != null) writeBytesAtomic(selection, previous)
				else check(!selection.exists() || selection.delete()) { "无法恢复上一个资源" }
				onRollback()
				error("引擎未能应用资源，已恢复上一次选择")
			}
		}
	}
}

private suspend fun waitForResourceReload(action: Int): Boolean {
	val request = ClientActivity.nativeRequestResourceReload(action)
	if(request == 0L) return false
	suspend fun awaitResult(): Int {
		var status = ClientActivity.nativeResourceReloadResult(request)
		while(status == 0) {
			delay(100)
			status = ClientActivity.nativeResourceReloadResult(request)
		}
		return status
	}
	val result = withTimeoutOrNull(20_000) { awaitResult() }
	if(result != null) return result == 1
	if(ClientActivity.nativeCancelResourceReload(request)) return false
	return awaitResult() == 1
}
