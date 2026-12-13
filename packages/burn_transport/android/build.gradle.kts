group = "com.burndrop.burn_transport"
version = "0.1.0"

buildscript {
    val kotlinVersion = "2.2.20"
    repositories {
        google()
        mavenCentral()
    }
    dependencies {
        classpath("com.android.tools.build:gradle:8.9.1")
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:$kotlinVersion")
    }
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

apply(plugin = "com.android.library")
apply(plugin = "org.jetbrains.kotlin.android")

configure<com.android.build.gradle.LibraryExtension> {
    namespace = "com.burndrop.burn_transport"
    compileSdk = 35

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        minSdk = 26
    }

    sourceSets {
        getByName("main") {
            java.srcDirs("src/main/kotlin")
        }
    }
}

tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

dependencies {
    add("implementation", "androidx.core:core-ktx:1.15.0")
    add("implementation", "androidx.core.uwb:uwb:1.0.0-alpha09")
    add("implementation", "org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    add("implementation", "com.google.android.gms:play-services-nearby:19.3.0")
}
