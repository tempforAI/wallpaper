package com.tempforai.wallpaper.ui

import android.net.Uri
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AddCircle
import androidx.compose.material.icons.filled.Category
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.Person
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.NavHostController
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import com.tempforai.wallpaper.R
import com.tempforai.wallpaper.ui.auth.AuthScreen
import com.tempforai.wallpaper.ui.category.BrowseScreen
import com.tempforai.wallpaper.ui.category.CategoriesScreen
import com.tempforai.wallpaper.ui.common.LocalAppContainer
import com.tempforai.wallpaper.ui.common.LocalSnackbarHostState
import com.tempforai.wallpaper.ui.detail.DetailScreen
import com.tempforai.wallpaper.ui.feed.FeedScreen
import com.tempforai.wallpaper.ui.profile.EarningsScreen
import com.tempforai.wallpaper.ui.profile.EditProfileScreen
import com.tempforai.wallpaper.ui.profile.MeScreen
import com.tempforai.wallpaper.ui.profile.MyListType
import com.tempforai.wallpaper.ui.profile.MyWallpapersScreen
import com.tempforai.wallpaper.ui.profile.PurchasesScreen
import com.tempforai.wallpaper.ui.profile.UserListScreen
import com.tempforai.wallpaper.ui.profile.UserListType
import com.tempforai.wallpaper.ui.profile.UserProfileScreen
import com.tempforai.wallpaper.ui.publish.PublishScreen
import com.tempforai.wallpaper.ui.search.SearchScreen
import com.tempforai.wallpaper.ui.settings.SettingsScreen
import com.tempforai.wallpaper.ui.store.PaywallScreen

object Routes {
    const val FEED = "feed"
    const val CATEGORIES = "categories"
    const val PUBLISH = "publish"
    const val ME = "me"
    const val DETAIL = "detail/{id}"
    const val SEARCH = "search"
    const val BROWSE = "browse?category={category}&tag={tag}&title={title}"
    const val AUTH = "auth"
    const val USER = "user/{id}"
    const val USER_LIST = "users/{id}/{type}"
    const val MY_LIST = "mine/{type}"
    const val PURCHASES = "purchases"
    const val EARNINGS = "earnings"
    const val EDIT_PROFILE = "edit_profile"
    const val SETTINGS = "settings"
    const val PAYWALL = "paywall"

    val topLevel = setOf(FEED, CATEGORIES, PUBLISH, ME)

    fun detail(id: String) = "detail/${Uri.encode(id)}"
    fun user(id: String) = "user/${Uri.encode(id)}"
    fun userList(id: String, type: UserListType) = "users/${Uri.encode(id)}/${type.name}"
    fun myList(type: MyListType) = "mine/${type.name}"
    fun browse(title: String, category: String? = null, tag: String? = null): String {
        val params = buildList {
            category?.let { add("category=${Uri.encode(it)}") }
            tag?.let { add("tag=${Uri.encode(it)}") }
            add("title=${Uri.encode(title)}")
        }
        return "browse?" + params.joinToString("&")
    }
}

/** Thin wrapper so screens do not depend on NavController directly. */
class AppNavigator(private val navController: NavHostController) {
    fun back() {
        navController.popBackStack()
    }

    fun topLevel(route: String) {
        navController.navigate(route) {
            popUpTo(navController.graph.findStartDestination().id) { saveState = true }
            launchSingleTop = true
            restoreState = true
        }
    }

    fun detail(id: String) = navController.navigate(Routes.detail(id))
    fun search() = navController.navigate(Routes.SEARCH)
    fun browseCategory(slug: String, name: String) = navController.navigate(Routes.browse(name, category = slug))
    fun browseTag(tag: String) = navController.navigate(Routes.browse("#$tag", tag = tag))
    fun auth() = navController.navigate(Routes.AUTH) { launchSingleTop = true }
    fun user(id: String) = navController.navigate(Routes.user(id))
    fun userList(id: String, type: UserListType) = navController.navigate(Routes.userList(id, type))
    fun myList(type: MyListType) = navController.navigate(Routes.myList(type))
    fun purchases() = navController.navigate(Routes.PURCHASES)
    fun earnings() = navController.navigate(Routes.EARNINGS)
    fun editProfile() = navController.navigate(Routes.EDIT_PROFILE)
    fun settings() = navController.navigate(Routes.SETTINGS)
    fun paywall() = navController.navigate(Routes.PAYWALL) { launchSingleTop = true }
}

private data class TopLevelItem(val route: String, val labelRes: Int, val icon: ImageVector)

private val topLevelItems = listOf(
    TopLevelItem(Routes.FEED, R.string.nav_home, Icons.Filled.Home),
    TopLevelItem(Routes.CATEGORIES, R.string.nav_categories, Icons.Filled.Category),
    TopLevelItem(Routes.PUBLISH, R.string.nav_publish, Icons.Filled.AddCircle),
    TopLevelItem(Routes.ME, R.string.nav_me, Icons.Filled.Person),
)

@Composable
fun WallpaperAppRoot() {
    val navController = rememberNavController()
    val navigator = remember(navController) { AppNavigator(navController) }
    val snackbarHostState = remember { SnackbarHostState() }
    val container = LocalAppContainer.current
    val context = LocalContext.current
    val backStackEntry by navController.currentBackStackEntryAsState()
    val currentRoute = backStackEntry?.destination?.route

    LaunchedEffect(container) {
        container.session.expired.collect {
            snackbarHostState.showSnackbar(context.getString(R.string.session_expired))
        }
    }

    CompositionLocalProvider(LocalSnackbarHostState provides snackbarHostState) {
        Scaffold(
            contentWindowInsets = WindowInsets(0, 0, 0, 0),
            snackbarHost = { SnackbarHost(snackbarHostState) },
            bottomBar = {
                if (currentRoute != null && currentRoute in Routes.topLevel) {
                    NavigationBar {
                        topLevelItems.forEach { item ->
                            val label = stringResource(item.labelRes)
                            NavigationBarItem(
                                selected = currentRoute == item.route,
                                onClick = { navigator.topLevel(item.route) },
                                icon = { Icon(item.icon, contentDescription = label) },
                                label = { Text(label) },
                            )
                        }
                    }
                }
            },
        ) { innerPadding ->
            NavHost(
                navController = navController,
                startDestination = Routes.FEED,
                modifier = Modifier
                    .padding(innerPadding)
                    .consumeWindowInsets(innerPadding),
            ) {
                composable(Routes.FEED) { FeedScreen(navigator) }
                composable(Routes.CATEGORIES) { CategoriesScreen(navigator) }
                composable(Routes.PUBLISH) { PublishScreen(navigator) }
                composable(Routes.ME) { MeScreen(navigator) }
                composable(Routes.SEARCH) { SearchScreen(navigator) }
                composable(Routes.AUTH) { AuthScreen(navigator) }
                composable(Routes.PURCHASES) { PurchasesScreen(navigator) }
                composable(Routes.EARNINGS) { EarningsScreen(navigator) }
                composable(Routes.EDIT_PROFILE) { EditProfileScreen(navigator) }
                composable(Routes.SETTINGS) { SettingsScreen(navigator) }
                composable(Routes.PAYWALL) { PaywallScreen(navigator) }
                composable(
                    Routes.DETAIL,
                    arguments = listOf(navArgument("id") { type = NavType.StringType }),
                ) { entry ->
                    DetailScreen(navigator, wallpaperId = entry.arguments?.getString("id").orEmpty())
                }
                composable(
                    Routes.USER,
                    arguments = listOf(navArgument("id") { type = NavType.StringType }),
                ) { entry ->
                    UserProfileScreen(navigator, userId = entry.arguments?.getString("id").orEmpty())
                }
                composable(
                    Routes.USER_LIST,
                    arguments = listOf(
                        navArgument("id") { type = NavType.StringType },
                        navArgument("type") { type = NavType.StringType },
                    ),
                ) { entry ->
                    val type = entry.arguments?.getString("type")
                        ?.let { name -> UserListType.entries.firstOrNull { it.name == name } }
                        ?: UserListType.FOLLOWERS
                    UserListScreen(navigator, userId = entry.arguments?.getString("id").orEmpty(), type = type)
                }
                composable(
                    Routes.MY_LIST,
                    arguments = listOf(navArgument("type") { type = NavType.StringType }),
                ) { entry ->
                    val type = entry.arguments?.getString("type")
                        ?.let { name -> MyListType.entries.firstOrNull { it.name == name } }
                        ?: MyListType.UPLOADS
                    MyWallpapersScreen(navigator, type = type)
                }
                composable(
                    Routes.BROWSE,
                    arguments = listOf(
                        navArgument("category") { type = NavType.StringType; nullable = true; defaultValue = null },
                        navArgument("tag") { type = NavType.StringType; nullable = true; defaultValue = null },
                        navArgument("title") { type = NavType.StringType; defaultValue = "" },
                    ),
                ) { entry ->
                    BrowseScreen(
                        nav = navigator,
                        category = entry.arguments?.getString("category"),
                        tag = entry.arguments?.getString("tag"),
                        title = entry.arguments?.getString("title").orEmpty(),
                    )
                }
            }
        }
    }
}
