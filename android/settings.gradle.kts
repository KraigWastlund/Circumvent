pluginManagement {
    repositories {
        google {
            content {
                includeGroupByRegex("com\\.android.*")
                includeGroupByRegex("com\\.google.*")
                includeGroupByRegex("androidx.*")
            }
        }
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "Circumvent"
include(":app")
// Shared Android code, a git submodule.
require(file("kraigkit/src").isDirectory) { "android/kraigkit is empty. Run: git submodule update --init" }
include(":kraigkit")
project(":kraigkit").buildFileName = "../kraigkit.gradle.kts"
