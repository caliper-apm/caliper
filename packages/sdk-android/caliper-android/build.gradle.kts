// Production Android Library module (com.android.library) — Zero React Native dependencies.
// Build inside Android Studio / AGP 8.7+ with compileSdk 35, minSdk 26 (graceful fallback on 24-25).
plugins {
    id("com.android.library")
    id("org.jetbrains.kotlin.android")
    `maven-publish`
    signing
}

group = "io.github.caliper-apm"
version = providers.gradleProperty("caliperVersion").orElse("1.12.1").get()

android {
    namespace = "io.caliper.apm.android"
    compileSdk = 35
    providers.gradleProperty("caliperNdkVersion").orNull?.let { ndkVersion = it }

    defaultConfig {
        minSdk = 26
        consumerProguardFiles("consumer-rules.pro")
        externalNativeBuild {
            cmake {
                cppFlags("-std=c++17")
            }
        }
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }

    publishing {
        singleVariant("release") {
            withSourcesJar()
            withJavadocJar()
        }
    }
}

dependencies {
    api(project(":caliper-core"))
    compileOnly("com.squareup.okhttp3:okhttp:4.12.0")
}

afterEvaluate {
    publishing {
        publications {
            create<MavenPublication>("release") {
                from(components["release"])
                artifactId = "caliper-android"
                pom {
                    name.set("Caliper APM Android SDK")
                    description.set("Native-first Android APM SDK (Kotlin + C++ NDK crash/ANR core, FrameMetrics fluency, OkHttp waterfall, Zero-PII diagnostics) with zero RN/Flutter dependencies.")
                    url.set("https://github.com/caliper-apm/caliper")
                    licenses {
                        license {
                            name.set("The Apache License, Version 2.0")
                            url.set("https://www.apache.org/licenses/LICENSE-2.0.txt")
                        }
                    }
                    developers {
                        developer {
                            id.set("caliper-apm")
                            name.set("Caliper APM Maintainers")
                            url.set("https://github.com/caliper-apm/caliper")
                        }
                    }
                    scm {
                        connection.set("scm:git:git://github.com/caliper-apm/caliper.git")
                        developerConnection.set("scm:git:ssh://github.com/caliper-apm/caliper.git")
                        url.set("https://github.com/caliper-apm/caliper")
                    }
                }
            }
        }
        repositories {
            val stagingDir = providers.gradleProperty("caliperMavenStagingDir").orNull
            if (!stagingDir.isNullOrBlank()) {
                maven {
                    name = "StagingDir"
                    url = uri(file(stagingDir))
                }
            }
        }
    }

    signing {
        val signingKey = providers.environmentVariable("CALIPER_SIGNING_KEY").orNull
        val signingPassword = providers.environmentVariable("CALIPER_SIGNING_PASSWORD").orNull
        isRequired = !signingKey.isNullOrBlank()
        if (!signingKey.isNullOrBlank()) {
            useInMemoryPgpKeys(signingKey, signingPassword ?: "")
            sign(publishing.publications)
        }
    }
}
