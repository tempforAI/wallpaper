package com.tempforai.wallpaper.ui.feed

import com.tempforai.wallpaper.data.api.ApiException
import com.tempforai.wallpaper.data.api.InMemoryTokenStore
import com.tempforai.wallpaper.data.mock.MockWallpaperRepository
import com.tempforai.wallpaper.data.repo.FeedTab
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class FeedViewModelTest {

    private val dispatcher = StandardTestDispatcher()
    private val repo = MockWallpaperRepository(InMemoryTokenStore(), latencyMs = 0, pageSize = 12)

    @Before
    fun setUp() {
        Dispatchers.setMain(dispatcher)
    }

    @After
    fun tearDown() {
        Dispatchers.resetMain()
    }

    @Test
    fun pagesUntilTheEnd() = runTest(dispatcher) {
        val vm = FeedViewModel({ repo }, initialTab = FeedTab.LATEST, loadCategories = false)
        assertTrue(vm.paging.value.isLoading)
        advanceUntilIdle()

        var state = vm.paging.value
        assertEquals(12, state.items.size)
        assertFalse(state.endReached)
        assertFalse(state.isLoading)

        vm.loadMore()
        advanceUntilIdle()
        state = vm.paging.value
        assertEquals(24, state.items.size)
        assertTrue(state.endReached)

        vm.loadMore() // no-op at the end
        advanceUntilIdle()
        assertEquals(24, vm.paging.value.items.size)
    }

    @Test
    fun refreshStartsOver() = runTest(dispatcher) {
        val vm = FeedViewModel({ repo }, initialTab = FeedTab.POPULAR, loadCategories = false)
        advanceUntilIdle()
        vm.loadMore()
        advanceUntilIdle()
        assertEquals(24, vm.paging.value.items.size)

        vm.refresh()
        assertTrue(vm.paging.value.isRefreshing)
        advanceUntilIdle()
        assertEquals(12, vm.paging.value.items.size)
        assertFalse(vm.paging.value.isRefreshing)
    }

    @Test
    fun followingTabWithoutLoginShowsError() = runTest(dispatcher) {
        val vm = FeedViewModel({ repo }, initialTab = FeedTab.LATEST, loadCategories = false)
        advanceUntilIdle()
        vm.selectTab(FeedTab.FOLLOWING)
        advanceUntilIdle()

        val state = vm.paging.value
        assertTrue(state.items.isEmpty())
        val error = state.error
        assertTrue(error is ApiException && error.isUnauthorized)
    }

    @Test
    fun kindFilterReloads() = runTest(dispatcher) {
        val vm = FeedViewModel({ repo }, initialTab = FeedTab.LATEST, loadCategories = false)
        advanceUntilIdle()
        vm.setKind(com.tempforai.wallpaper.data.model.WallpaperKind.LIVE)
        advanceUntilIdle()
        val items = vm.paging.value.items
        assertTrue(items.isNotEmpty())
        assertTrue(items.all { it.kind == com.tempforai.wallpaper.data.model.WallpaperKind.LIVE })
    }
}
