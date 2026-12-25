package com.ktw.circumvent.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.staggeredgrid.LazyVerticalStaggeredGrid
import androidx.compose.foundation.lazy.staggeredgrid.StaggeredGridCells
import androidx.compose.foundation.lazy.staggeredgrid.StaggeredGridItemSpan
import androidx.compose.foundation.lazy.staggeredgrid.items
import androidx.compose.foundation.lazy.staggeredgrid.rememberLazyStaggeredGridState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.key
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.util.GifResult

/** Trending GIFs with a search box. Tapping one sends it. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun GifPickerSheet(picker: GifPicker, onPicked: (GifResult) -> Unit, onClose: () -> Unit) {
    ModalBottomSheet(
        onDismissRequest = onClose,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
    ) {
        Column(Modifier.fillMaxWidth().fillMaxHeight(0.92f).imePadding()) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp),
            ) {
                Text(
                    "GIFs",
                    style = MaterialTheme.typography.titleLarge,
                    modifier = Modifier.weight(1f).semantics { heading() },
                )
                TextButton(onClick = onClose) { Text("Cancel") }
            }
            SearchBox(picker)
            Box(Modifier.weight(1f).fillMaxWidth()) {
                if (picker.results.isEmpty()) EmptyState(picker) else Grid(picker, onPicked)
            }
            Text(
                "Powered by KLIPY",
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth().padding(vertical = 6.dp),
            )
        }
    }
}

@Composable
private fun SearchBox(picker: GifPicker) {
    val focus = LocalFocusManager.current
    OutlinedTextField(
        value = picker.searchText,
        onValueChange = picker::onSearchChanged,
        // KLIPY requires this wording.
        placeholder = { Text("Search KLIPY") },
        leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null) },
        trailingIcon = if (picker.searchText.isEmpty()) {
            null
        } else {
            {
                IconButton(onClick = { picker.onSearchChanged("") }) {
                    Icon(Icons.Filled.Clear, contentDescription = "Clear search")
                }
            }
        },
        singleLine = true,
        shape = RoundedCornerShape(28.dp),
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { focus.clearFocus() }),
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
    )
}

@Composable
private fun EmptyState(picker: GifPicker) {
    Box(Modifier.fillMaxSize().padding(horizontal = 24.dp, vertical = 48.dp), contentAlignment = Alignment.TopCenter) {
        when {
            picker.error != null -> ErrorNotice(picker)
            picker.isEmpty -> Text("No GIFs found.", color = MaterialTheme.colorScheme.onSurfaceVariant)
            else -> CircularProgressIndicator()
        }
    }
}

@Composable
private fun ErrorNotice(picker: GifPicker) {
    Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.fillMaxWidth()) {
        Text(
            picker.error.orEmpty(),
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
            modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
        )
        TextButton(onClick = picker::tryAgain) { Text("Try Again") }
    }
}

/** Two columns. Each next GIF goes to the shorter one, so KLIPY's order is kept from top to bottom. */
@Composable
private fun Grid(picker: GifPicker, onPicked: (GifResult) -> Unit) = key(picker.loadedQuery) {
    val gridState = rememberLazyStaggeredGridState()
    val focus = LocalFocusManager.current
    LaunchedEffect(gridState) {
        snapshotFlow { gridState.isScrollInProgress }.collect { if (it) focus.clearFocus() }
    }
    LaunchedEffect(gridState, picker) {
        snapshotFlow {
            val last = gridState.layoutInfo.visibleItemsInfo.maxOfOrNull { it.index }
            last != null && last >= picker.results.size - 6 && picker.canLoadMore
        }.collect { if (it) picker.loadMore() }
    }
    LazyVerticalStaggeredGrid(
        columns = StaggeredGridCells.Fixed(2),
        state = gridState,
        contentPadding = PaddingValues(8.dp),
        verticalItemSpacing = 6.dp,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        modifier = Modifier.fillMaxSize(),
    ) {
        items(picker.results, key = { it.id }) { gif ->
            val image = rememberGifImage(gif.preview.url)
            GifImage(
                image,
                Modifier
                    .fillMaxWidth()
                    .aspectRatio(gif.preview.width.toFloat() / gif.preview.height)
                    .clip(RoundedCornerShape(8.dp))
                    .clickable(onClickLabel = "Send this GIF") { onPicked(gif) }
                    .semantics { contentDescription = gif.full.title ?: "GIF" },
            )
        }
        if (picker.error != null || picker.isLoadingMore) {
            item(span = StaggeredGridItemSpan.FullLine) {
                if (picker.error != null) {
                    ErrorNotice(picker)
                } else {
                    Box(Modifier.fillMaxWidth().padding(8.dp), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator()
                    }
                }
            }
        }
    }
}
