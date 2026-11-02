import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// release 签名：密钥与口令放在 `android/key.properties`（已进 .gitignore），keystore 本身
// 放在仓库外（本机 `C:/Users/User/.android/lmc-release.p12`）。文件不存在时（别人的机器 / CI）
// 退回 debug 密钥，`flutter build apk --release` 仍能跑，只是换台机器就不能覆盖安装。
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseKey = keystorePropertiesFile.exists()
if (hasReleaseKey) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

android {
    namespace = "com.lmc.localmediacenter"
    compileSdk = flutter.compileSdkVersion
    // 不写 ndkVersion：项目里没有任何原生代码，写了会触发 Flutter 插件去下载
    // 一整套 NDK (约 1 GB)，首次构建白等半小时。

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.lmc.localmediacenter"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // MANAGE_EXTERNAL_STORAGE 从 API 30 起才有；更老的设备不做旧权限分支。
        minSdk = 30
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKey) {
            // 缺键时报一句中文，别让 `file(null)` 抛一句 Kotlin NPE —— 那串
            // 「lateinit property ... is null」对配置签名的人毫无帮助。
            fun requiredProperty(key: String): String =
                keystoreProperties.getProperty(key)?.takeIf { it.isNotBlank() }
                    ?: throw GradleException(
                        "android/key.properties 缺少 $key：release 签名需要 " +
                            "storeFile / storePassword / keyAlias / keyPassword 四项，" +
                            "缺了就删掉整个文件退回 debug 密钥。",
                    )
            create("release") {
                storeFile = file(requiredProperty("storeFile"))
                storePassword = requiredProperty("storePassword")
                keyAlias = requiredProperty("keyAlias")
                keyPassword = requiredProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // 有 key.properties 就用自有密钥，否则退回 debug 密钥（见文件顶部说明）。
            signingConfig = if (hasReleaseKey) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
