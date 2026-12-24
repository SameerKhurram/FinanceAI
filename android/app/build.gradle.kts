import java.util.Properties

plugins {
    id("com.android.application")
    id("com.google.gms.google-services")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.example.ai_finance_app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.ai_finance_app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    flavorDimensions += "environment"
    productFlavors {
        create("development") {
            dimension = "environment"
            applicationIdSuffix = ".dev"
            versionNameSuffix = "-dev"
        }
        create("production") {
            dimension = "environment"
        }
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

// Keep root google-services.json as production config. The development flavor
// must have a separate file and an explicitly matching project ID; otherwise
// the Google Services plugin could fall back to production configuration.
val environmentPropertiesFile = project.file("../financeai-environments.properties")
val environmentProperties = Properties().apply {
    if (environmentPropertiesFile.exists()) {
        environmentPropertiesFile.inputStream().use { input -> this.load(input) }
    }
}

fun configuredProjectId(propertyName: String): String? {
    val value = environmentProperties.getProperty(propertyName)?.trim()
    return if (value.isNullOrEmpty()) null else value
}

fun googleServicesProjectId(configFile: File): String? {
    if (!configFile.isFile) return null
    val content = configFile.readText()
    return Regex("\"project_id\"\\s*:\\s*\"([^\"]+)\"")
        .find(content)?.groupValues?.get(1)
}

val verifyDevelopmentFirebaseConfig = tasks.register("verifyDevelopmentFirebaseConfig") {
    doLast {
        val expectedId = configuredProjectId("financeai.development.firebaseProjectId")
            ?: throw GradleException("Set financeai.development.firebaseProjectId in android/financeai-environments.properties.")
        val config = file("src/development/google-services.json")
        val actualId = googleServicesProjectId(config)
            ?: throw GradleException("Add the development project's google-services.json at android/app/src/development/google-services.json.")
        if (actualId != expectedId) {
            throw GradleException("Development Firebase project ID does not match its local project setting.")
        }
        if (actualId == "financeai-52905") {
            throw GradleException("The development flavor cannot use the production Firebase project.")
        }
    }
}

val verifyProductionFirebaseConfig = tasks.register("verifyProductionFirebaseConfig") {
    doLast {
        val actualId = googleServicesProjectId(file("google-services.json"))
        if (actualId != "financeai-52905") {
            throw GradleException("The production Firebase config is missing or does not match the intended project.")
        }
    }
}

tasks.configureEach {
    when {
        name.contains("Development", ignoreCase = true) && name != verifyDevelopmentFirebaseConfig.name ->
            dependsOn(verifyDevelopmentFirebaseConfig)
        name.contains("Production", ignoreCase = true) && name != verifyProductionFirebaseConfig.name ->
            dependsOn(verifyProductionFirebaseConfig)
    }
}

flutter {
    source = "../.."
}
